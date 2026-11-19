`timescale 1ns/1ps
// Tang Mega 138K NEO: 12 onset-pressure keys, 32 synth contexts, 48 kHz.
// All audio/control logic uses 50 MHz sys_clk; HDMI has its own PLL domains.
// Main source: fennir1/fpga_test e246192; see docs/CHANGELOG.md.
// Pressure is latched once per onset. Calibration values below require measurement.
module top #(
    parameter integer VOICE_COUNT = 32,       // power of two: 1/2/4/8/16/32
    parameter integer BASE_NOTE = 60,
    parameter integer FIXED_VELOCITY = 96,
    parameter [6:0]   CUSTOM_BRIGHTNESS = 7'd96,
    // These legacy calibration parameters now apply to brightness channel 12.
    parameter [13:0]  SLIDER_LOW_CODE = 14'd0,
    parameter [13:0]  SLIDER_HIGH_CODE = 14'd1572,
    parameter integer SLIDER_REVERSE = 0,
    // Runtime behaviour: 2 ms capture, no pre-touch cache. 16 is an audible-floor
    // starting point, NOT a measured calibration; use 1 to restore the old floor.
    parameter integer VELOCITY_CAPTURE_US = 2000,
    parameter integer ADC_SLIDER_PERIOD_US = 5000, // each slider; staggered requests
    parameter [6:0] MIN_ONSET_VELOCITY = 7'd24,
    parameter integer EVENT_FIFO_DEPTH = 16,
    parameter integer MIX_HEADROOM_SHIFT = 2,
    // Packed arrays: channel 0 is RIGHTMOST / least-significant slice.
    parameter [167:0] PRESSURE_LOW_CODES  = {12{14'd64}},
    parameter [167:0] PRESSURE_HIGH_CODES = {12{14'd1900}},
    parameter [167:0] PRESSURE_ON_CODES   = {12{14'd96}},
    parameter [167:0] PRESSURE_OFF_CODES  = {12{14'd64}},
    parameter [11:0] PRESSURE_REVERSE_MASK = 12'd0,
    
    parameter [41:0] SLIDER_LOW_CODES = {14'd0,14'd0,SLIDER_LOW_CODE},
    parameter [41:0] SLIDER_HIGH_CODES = {14'd1572,14'd1572,SLIDER_HIGH_CODE},
    parameter [2:0] SLIDER_REVERSE_MASK = {2'b00,(SLIDER_REVERSE!=0)},
    
    parameter integer BT_BAUD = 9600
)(
    input  wire sys_clk,
    input  wire key_reset_n, // AA13, active LOW. Not old active-high rst/F4.
    inout  wire mpr_scl,
    inout  wire mpr_sda,
    input  wire mpr_irq_n,   // active-low IRQ; controller uses IRQ plus fallback polling
    input wire button_vibrato_s,
    input wire button_timbre_s,  // T18
    input wire button_octave_up_s,    // T21：升八度
    input wire button_octave_down_s,  // Y21：降八度
    input wire button_fx_s, 
    input wire button_fx_bypass_s,
    input wire button_autoplay_s,
    input wire button_hdmi_s,
    input wire enc_a, // 接编码器 CLK
    input wire enc_b, // 接编码器 DT
    input  wire ultrasonic_echo,
    input wire [14:0] sensor_adc_p,
    input wire [14:0] sensor_adc_n,
    input  wire bt_rx,
    output wire bt_tx,
    output wire ultrasonic_trig,
    output wire HP_BCK,
    output wire HP_WS,
    output wire HP_DIN,
    output wire PA_EN,
    output wire rgb_out,
    output wire uart_tx_out,
    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_d_p,
    output wire [2:0] tmds_d_n,
    output wire lcd_sclk,
    output wire lcd_mosi,
    output wire lcd_cs_n,
    output wire lcd_dc,
    output wire lcd_rst_n,
    output wire lcd_bl
);
    localparam integer CLK_HZ = 50000000;
    localparam integer SAMPLE_RATE = 48000; // must match note_to_freq_word table

    // ~1.31 ms power-up reset; asynchronous button assertion, synchronous release.
    // Initial values map to FPGA power-up registers, as in the existing test tops.
    reg [15:0] por_count = 0;
    reg [1:0] reset_sync = 0;
    reg [1:0] irq_sync = 2'b11;
    wire power_ready = &por_count;
    wire rst_n = reset_sync[1];
    always @(posedge sys_clk) begin
        if (!power_ready) por_count <= por_count + 1'b1;
        irq_sync <= {irq_sync[0], mpr_irq_n};
    end
    always @(posedge sys_clk or negedge key_reset_n) begin
        if (!key_reset_n) reset_sync <= 0;
        else if (!power_ready) reset_sync <= 0;
        else reset_sync <= {reset_sync[0], 1'b1};
    end

    wire [11:0] touch_state;
    wire touch_valid, sensor_ready, sensor_error;
    wire [3:0] sensor_error_code;
    wire [7:0] sensor_error_register;
    wire [15:0] sensor_error_count, sensor_recovery_count;
    wire [3:0] sensor_last_error_code;
    wire [7:0] sensor_last_error_register;
    mpr121_ctrl #(
        .CLK_HZ(CLK_HZ), .I2C_HZ(100000), .DEVICE_ADDR(7'h5A)
    ) u_sensor (
        .clk(sys_clk), .rst_n(rst_n), .scl(mpr_scl), .sda(mpr_sda), .irq_n(mpr_irq_n),
        .touch_state(touch_state), .touch_valid(touch_valid),
        .ready(sensor_ready), .error(sensor_error),
        .error_code(sensor_error_code), .error_register(sensor_error_register),
        .error_count(sensor_error_count),
    .recovery_count(sensor_recovery_count),
    .last_error_code(sensor_last_error_code),
    .last_error_register(sensor_last_error_register)
    );

    wire [11:0] key_gate, key_on, key_off;
    wire key_event_valid;
    wire [83:0] key_notes, key_velocities;
    touch_note_mapper #(
        .BASE_NOTE(BASE_NOTE), .FIXED_VELOCITY(FIXED_VELOCITY)
    ) u_mapper (
        .clk(sys_clk), .rst_n(rst_n), .touch_state(touch_state),
        .touch_valid(touch_valid), .sensor_ready(sensor_ready),
        .sensor_error(sensor_error), .note_gate(key_gate),
        .note_on(key_on), .note_off(key_off), .event_valid(key_event_valid),
        .note_ids(key_notes), .velocities(key_velocities)
    );

    // Fault/initialization mutes the PA and clears the complete audio path.
    // Sensor and UART continue to run so a failure is visible.
    wire audio_rst_n = rst_n && sensor_ready && !sensor_error;
    assign PA_EN = !audio_rst_n;
    wire octave_up_press;
    wire octave_down_press;

    wire [83:0] octave_key_notes;
    wire [11:0] octave_note_valid;
    wire signed [7:0] lcd_octave_offset;
    // 升八度按钮：同步、消抖，按下一次产生一个事件。
    button_event #(
        .DEBOUNCE_CYCLES(250000), // 50 MHz 下约 5 ms
        .PRESSED_LEVEL(1'b1)
    ) u_octave_up_button (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .button_in(button_octave_up_s),
        .held(),
        .press_event(octave_up_press),
        .release_event()
    );

    // 降八度按钮。
    button_event #(
        .DEBOUNCE_CYCLES(250000),
        .PRESSED_LEVEL(1'b1)
    ) u_octave_down_button (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .button_in(button_octave_down_s),
        .held(),
        .press_event(octave_down_press),
        .release_event()
    );
    wire [83:0] bt_key_table_notes;
    wire bt_key_table_modified;
    wire bt_t_set, bt_v_set, bt_o_set, bt_f_set;
    wire [2:0] bt_t_value;
    wire [6:0] bt_v_value;
    wire signed [3:0] bt_o_value;
    wire [1:0] bt_f_value;
    wire bt_vibrato, bt_test_mode, bt_game_running;
    // 测试模式：组合键入口 u_test_mode，强制策略 u_test_mode_policy。
    // 蓝牙 M,1 已经由 bt_app_link 锁存成 bt_test_mode，这里只做合并。
    wire test_mode_key;
    wire test_mode = test_mode_key | bt_test_mode;
    wire [2:0] timbre_sel_engine;
    wire test_fx_bypass, test_vibrato_disable, test_freeze;
    wire test_octave_disable, test_autoplay_disable;

    // 参数回读 / 新增设置
    wire        br_set, wd_set, pb_set, fxb_set, fxb_val;
    wire [6:0]  br_val, wd_val, pb_val;
    wire [6:0]  br_setting, wd_setting, pb_setting;
    wire [1:0]  br_src, wd_src, pb_src;
    wire [1:0]  timbre_src, volume_src, octave_src;
    wire [1:0]  fx_selected_mode, fx_mode_src, fx_bypass_src;
    wire        fx_bypass_state;
    wire [2:0]  eff_timbre;
    wire [1:0]  eff_timbre_src;
    wire signed [3:0] eff_octave;
    wire [1:0]  eff_octave_src;
    wire        eff_vibrato;
    wire [1:0]  eff_vibrato_src;
    // 本地跟弹入口（F19 长按）在本次构建中关闭：队友已集成的 v1 没有它。
    // BT 跟弹游戏（XG）保留，game_local_* 恒 0。
    wire game_toggle = 1'b0;
    wire game_local_start = 1'b0;
    wire game_local_stop  = 1'b0;
    // 游戏只认 60..71 这几个绝对音高，八度一旦非 0 目标键就匹配不上，
    // game_core 会立刻报 fault 2 退出。所以游戏期间把八度强制归 0；
    // 再加上按下那一拍，覆盖 bt_game_running 还没拉高时的第一个判定周期。
    wire game_octave_force = bt_game_running | game_local_start;
    // 接在 mapper 与 allocator 之间。
    octave_control #(
        .MIN_OCTAVE(-2),
        .MAX_OCTAVE(2),
        .DEFAULT_OCTAVE(0)
    ) u_octave_control (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .note_ids_out(octave_key_notes),
        .octave_offset(lcd_octave_offset),
        .octave_changed(),
        .at_min(),
        .at_max(),
        .note_valid(octave_note_valid),
        .range_error(),
        .up_event(octave_up_press && !bt_game_running && !test_octave_disable),
        .down_event(octave_down_press && !bt_game_running && !test_octave_disable),
        .ext_set(bt_o_set | test_octave_disable | game_octave_force),
        .ext_value((test_octave_disable | game_octave_force) ? 4'sd0 : bt_o_value),
        .src(octave_src),
        .note_ids_in(bt_key_table_modified ? bt_key_table_notes : key_notes)
    );
    // Collect the peak NEW pressure sample during the 2ms onset window,
    // then latch velocity. No sample in time: use FIXED_VELOCITY.
    // Total touch-to-audio latency <5ms still requires hardware measurement.
    localparam integer VELOCITY_CAPTURE_CYCLES = (CLK_HZ / 1000000) * VELOCITY_CAPTURE_US;
    wire [83:0] adc_pressure_value;
    wire [11:0] adc_pressure_valid, adc_pressure_updated;
    wire [20:0] adc_slider_position;
    wire [2:0] adc_slider_valid;
    wire [11:0] velocity_key_gate, velocity_key_on;
    wire [83:0] velocity_key_values;
    wire velocity_event_valid;
    wire [11:0] velocity_capture_busy, velocity_fallback_used;
    wire [95:0] velocity_captured_samples;
    wire [11:0] velocity_zero_peak;
    wire allocator_fifo_overflow;
    wire [15:0] adc_timeout_count;
    wire [31:0] adc_last_slot_cycles, adc_last_round_cycles;
    wire [14:0] adc_channel_valid, adc_channel_overrange, adc_channel_stale;
    wire [209:0] adc_raw_values;
    wire adc_processing_overrun;

    adc15_bank2 #(
        .CLK_HZ(CLK_HZ),
        .SLIDER_PERIOD_CYCLES((CLK_HZ/1000000)*ADC_SLIDER_PERIOD_US),
        .STALE_MS(100),
        // PLACEHOLDERS: calibrate each sensor; channel0 is the low slice.
        .LOW_CODES({SLIDER_LOW_CODES,PRESSURE_LOW_CODES}),
        .HIGH_CODES({SLIDER_HIGH_CODES,PRESSURE_HIGH_CODES}),
        .PRESS_ON_CODES(PRESSURE_ON_CODES),
        .PRESS_OFF_CODES(PRESSURE_OFF_CODES),
        .REVERSE_MASK({SLIDER_REVERSE_MASK,PRESSURE_REVERSE_MASK})
    ) u_adc15 (
        .clk(sys_clk), .rst_n(rst_n),
        .adc_p(sensor_adc_p), .adc_n(sensor_adc_n),
        // key_on bridges the first clock before capture_busy is asserted.
        // key_gate cancels released keys; no background pressure polling.
        .pressure_capture((velocity_capture_busy | key_on) & key_gate),
        .pressure_value(adc_pressure_value), .pressure_valid(adc_pressure_valid),
        .pressure_updated(adc_pressure_updated), .pressure_active(),
        .slider_position(adc_slider_position), .slider_valid(adc_slider_valid),
        .slider_updated(), .channel_valid(adc_channel_valid),
        .channel_overrange(adc_channel_overrange), .channel_stale(adc_channel_stale),
        .raw_values(adc_raw_values), .filtered_values(), .pad_enable_debug(),
        .pending_debug(), .active_channel(), .sample_valid_debug(),
        .sample_error_debug(), .sample_channel_debug(), .error_code(),
        .timeout_count(adc_timeout_count), .pressure_round_done(), .superframe_done(),
        .last_slot_cycles(adc_last_slot_cycles),
        .last_pressure_round_cycles(adc_last_round_cycles),
        .processing_overrun(adc_processing_overrun)
    );

    // Save the note ID and its range validity when touch starts. Octave changes
    // during the pressure window must not retune an onset already waiting.
    reg [83:0] velocity_key_notes;
    reg [11:0] velocity_note_allowed;
    integer velocity_note_index;
    always @(posedge sys_clk or negedge audio_rst_n) begin
        if (!audio_rst_n) begin
            velocity_key_notes <= 0;
            velocity_note_allowed <= 0;
        end else begin
            for (velocity_note_index=0; velocity_note_index<12;
                 velocity_note_index=velocity_note_index+1) begin
                if (!key_gate[velocity_note_index])
                    velocity_note_allowed[velocity_note_index] <= 0;
                if (key_on[velocity_note_index]) begin
                    velocity_key_notes[velocity_note_index*7 +:7] <=
                        octave_key_notes[velocity_note_index*7 +:7];
                    velocity_note_allowed[velocity_note_index] <=
                        octave_note_valid[velocity_note_index];
                end
            end
        end
    end
    key_onset_velocity_bank #(
        .KEYS(12), .CLK_HZ(CLK_HZ),
        .CAPTURE_CYCLES(VELOCITY_CAPTURE_CYCLES),
        // Require a NEW conversion for onset. No pre-touch zero seeds.
        .PRE_CAPTURE_CYCLES(0), .DEFAULT_VELOCITY(FIXED_VELOCITY),
        .MIN_VELOCITY(MIN_ONSET_VELOCITY)
    ) u_velocity_bank (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .key_gate_in(key_gate), .key_on_in(key_on),
        .pressure_value(adc_pressure_value), .pressure_valid(adc_pressure_valid),
        .pressure_updated(adc_pressure_updated),
        .key_gate_out(velocity_key_gate), .key_on_out(velocity_key_on),
        .event_valid(velocity_event_valid), .key_velocities(velocity_key_values),
        .capture_busy(velocity_capture_busy), .fallback_used(velocity_fallback_used),
        .captured_samples(velocity_captured_samples),.zero_peak(velocity_zero_peak)
    );

    wire [6:0] expression_brightness, expression_wet;
    wire signed [15:0] expression_bend_q15;
    wire expression_wet_valid, expression_wet_strobe;
    slider_controls #(
        .CLK_HZ(CLK_HZ), .BRIGHTNESS_DEFAULT(CUSTOM_BRIGHTNESS)
    ) u_slider_controls (
        .clk(sys_clk), .rst_n(audio_rst_n), .freeze(test_freeze),
        .timbre_pos(adc_slider_position[0 +:7]), .timbre_valid(adc_slider_valid[0]),
        .bend_pos(adc_slider_position[7 +:7]), .bend_valid(adc_slider_valid[1]),
        .wet_pos(adc_slider_position[14 +:7]), .wet_valid(adc_slider_valid[2]),
        .bt_br_set(br_set), .bt_br_val(br_val),
        .bt_wd_set(wd_set), .bt_wd_val(wd_val),
        .bt_pb_set(pb_set), .bt_pb_val(pb_val),
        .br_setting(br_setting), .wd_setting(wd_setting), .pb_setting(pb_setting),
        .br_src(br_src), .wd_src(wd_src), .pb_src(pb_src),
        .brightness(expression_brightness), .bend_q15(expression_bend_q15),
        .fx_wet_position(expression_wet), .fx_wet_valid(expression_wet_valid),
        .fx_wet_strobe(expression_wet_strobe)
    );
    wire [VOICE_COUNT-1:0] voice_gate, voice_trigger, voice_active;
    wire [VOICE_COUNT*7-1:0] voice_notes, voice_velocities;
    wire [11:0] autoplay_mix_gate, autoplay_mix_on;
    wire [83:0] autoplay_mix_notes, autoplay_mix_velocities;
    wire autoplay_mix_event_valid;
    wire bt_alloc_valid;
    wire [11:0] bt_alloc_gate, bt_alloc_on;
    wire [83:0] bt_alloc_notes, bt_alloc_velocities;
    wire signed [15:0] bt_audio_sample;
    wire bt_audio_valid;
    wire bt_guide_enable, bt_playback_inhibit;
    wire [11:0] bt_game_guide_keys;
    // 跟弹页用的游戏进度，只读显示，不进发声通路。
    wire [7:0] bt_game_index, bt_game_count;
    wire [1:0] bt_game_song;
    wire [6:0] bt_game_pitch;
    wire [15:0] bt_game_target_start;
    wire [7:0] bt_game_target_duration;
    wire [5:0] bt_game_beat;
    wire signed [15:0] mixed_sample;
    wire mixed_valid;
    music_voice_allocator #(
        .VOICE_COUNT(VOICE_COUNT),.EVENT_FIFO_DEPTH(EVENT_FIFO_DEPTH)
    ) u_allocator (
        .clk(sys_clk),
        .rst_n(audio_rst_n),

        .event_valid(bt_alloc_valid),
        .key_gate(bt_alloc_gate),
        .key_on(bt_alloc_on),
        .key_notes(bt_alloc_notes),
        .key_velocities(bt_alloc_velocities),

        .env_active(voice_active),
        .voice_gate(voice_gate),
        .voice_trigger(voice_trigger),
        .voice_notes(voice_notes),
        .voice_velocities(voice_velocities),
        .event_fifo_overflow(allocator_fifo_overflow)
    );
    wire sample_ce;
    wire led_guide_mode;
    wire bt_playback_set, bt_playback_run;
    wire [3:0] bt_playback_song, autoplay_song;
    wire [15:0] autoplay_tick;
    // 下载槽：蓝牙写入口 + 头部，从 bt_app_link 送到 autoplay_player 的下载音序器
    wire        dl_wr_en;
    wire [7:0]  dl_wr_addr;
    wire [35:0] dl_wr_data;
    wire        dl_valid;
    wire [7:0]  dl_events;
    wire [15:0] dl_fpt;
    bt_app_link #(
        .CLK_HZ(CLK_HZ),
        .BAUD(BT_BAUD),
        .BASE_NOTE(BASE_NOTE),
        .REMOTE_DRUM_ENABLE(1),
        .AUTOPLAY_CONTROL_ENABLE(1),
        .LAST_BUILTIN_SONG(4'd5)
    ) u_bt_app (
        .clk(sys_clk), .rst_n(rst_n), .audio_rst_n(audio_rst_n),
        .sample_ce(sample_ce), .bt_rx(bt_rx), .bt_tx(bt_tx),

        .playback_running(led_guide_mode),
        .playback_song(autoplay_song),
        .playback_tick(autoplay_tick),
        .playback_set(bt_playback_set),
        .playback_run(bt_playback_run),
        .playback_select(bt_playback_song),
        .event_valid(bt_alloc_valid),
        .key_gate(bt_alloc_gate),
        .key_on(bt_alloc_on),
        .key_notes(bt_alloc_notes),
        .key_velocities(bt_alloc_velocities),

        .music_sample(mixed_sample),
        .music_valid(mixed_valid),
        .audio_sample(bt_audio_sample),
        .audio_valid(bt_audio_valid),

        .guide_enable(bt_guide_enable),
        .guide_mask(bt_game_guide_keys),
        .playback_inhibit(bt_playback_inhibit),

        .physical_on(velocity_key_on & velocity_note_allowed),
        .physical_velocities(velocity_key_values),
        .effective_key_notes(octave_key_notes),

        .original_valid(autoplay_mix_event_valid),
        .original_gate(autoplay_mix_gate),
        .original_on(autoplay_mix_on),
        .original_notes(autoplay_mix_notes),
        .original_velocities(autoplay_mix_velocities),
 

        .key_table_notes(bt_key_table_notes),
        .key_table_modified(bt_key_table_modified),
        .t_set(bt_t_set), .t_val(bt_t_value),
        .v_set(bt_v_set), .v_val(bt_v_value),
        .o_set(bt_o_set), .o_val(bt_o_value),
        .f_set(bt_f_set), .f_val(bt_f_value),
        .bt_vibrato(bt_vibrato), .test_mode(bt_test_mode),
        .game_running(bt_game_running),
        .guide_next_key(), .guide_ticks_to_target(), .guide_beat(bt_game_beat),
        .local_game_start(game_local_start), .local_game_stop(game_local_stop),
        .game_index(bt_game_index), .game_count(bt_game_count),
        .game_song_id(bt_game_song), .game_target_pitch(bt_game_pitch),
        .game_target_start(bt_game_target_start),
        .game_target_duration(bt_game_target_duration),

        .dl_wr_en(dl_wr_en), .dl_wr_addr(dl_wr_addr), .dl_wr_data(dl_wr_data),
        .dl_valid(dl_valid), .dl_events(dl_events), .dl_fpt(dl_fpt),

        .br_set(br_set), .br_val(br_val),
        .wd_set(wd_set), .wd_val(wd_val),
        .pb_set(pb_set), .pb_val(pb_val),
        .fxb_set(fxb_set), .fxb_val(fxb_val),
        .cur_timbre(eff_timbre), .cur_timbre_src(eff_timbre_src),
        .cur_volume(master_volume), .cur_volume_src(volume_src),
        .cur_octave(eff_octave), .cur_octave_src(eff_octave_src),
        .cur_effect(fx_selected_mode), .cur_effect_src(fx_mode_src),
        .cur_vibrato(eff_vibrato), .cur_vibrato_src(eff_vibrato_src),
        .cur_brightness(br_setting), .cur_brightness_src(br_src),
        .cur_wet(wd_setting), .cur_wet_src(wd_src),
        .cur_bend(pb_setting), .cur_bend_src(pb_src),
        .cur_bypass(fx_bypass_state), .cur_bypass_src(fx_bypass_src)
    );

    wire [11:0] led_guide_keys;
    wire [5:0] autoplay_beat;
    autoplay_player #(
        .CLK_HZ(CLK_HZ),
        .BASE_NOTE(BASE_NOTE),
        .PRESSED_LEVEL(1'b1),
        .LOOP_ENABLE(0)              // 0：播放一次；1：循环当前曲目
    ) u_autoplay (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .sample_ce(sample_ce),
        .button_in(button_autoplay_s),

        // 沿用当前八度和起音压力处理后的手动音符。
        .key_gate(velocity_key_gate & velocity_note_allowed),
        .key_on(velocity_key_on & velocity_note_allowed),
        .key_notes(velocity_key_notes),
        .key_velocities(velocity_key_values),
        .key_event_valid(velocity_event_valid),

        .mix_gate(autoplay_mix_gate),
        .mix_on(autoplay_mix_on),
        .mix_notes(autoplay_mix_notes),
        .mix_velocities(autoplay_mix_velocities),
        .mix_event_valid(autoplay_mix_event_valid),
        .ext_playback_set(bt_playback_set),
        .ext_playback_run(bt_playback_run),
        .ext_playback_song(bt_playback_song),
        .playback_inhibit(bt_playback_inhibit | test_autoplay_disable),
        .song_sel(autoplay_song),
        .tick_pos(autoplay_tick),
        .playing(led_guide_mode),
        .song_end(),
        .seq_gate_debug(led_guide_keys),
        .seq_on_debug(),
        .guide_beat_pos(autoplay_beat),

        .dl_wr_en(dl_wr_en), .dl_wr_addr(dl_wr_addr), .dl_wr_data(dl_wr_data),
        .dl_valid(dl_valid), .dl_events(dl_events), .dl_fpt(dl_fpt)
    );

    wire timbre_press;
    wire timbre_held;
    wire [2:0] timbre_sel;
    button_event #(
        .DEBOUNCE_CYCLES(250000),
        .PRESSED_LEVEL(1'b1)
    ) u_timbre_button (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .button_in(button_timbre_s),
        .held(timbre_held), .press_event(timbre_press), .release_event()
    );
    timbre_control #(.DEFAULT_TIMBRE(3'd0),.ENABLE_GUITAR(1)) u_timbre_control (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .timbre_press(timbre_press), .timbre_sel(timbre_sel),
        .ext_set(bt_t_set), .ext_value(bt_t_value),
        .src(timbre_src)
    );

    // The allocator outputs note IDs; the new poly engine expects phase steps.
    wire [VOICE_COUNT*32-1:0] voice_freq_words;
    genvar voice_index;
    generate
        for (voice_index=0; voice_index<VOICE_COUNT;
             voice_index=voice_index+1) begin : g_note_frequency
            note_to_freq_word u_note_frequency (
                .note_id(voice_notes[voice_index*7 +: 7]),
                .freq_word(voice_freq_words[voice_index*32 +: 32])
            );
        end
    endgenerate

    // Insert after g_note_frequency's endgenerate, before u_engine.
    wire [VOICE_COUNT*32-1:0] voice_freq_words_bent;
    genvar bend_voice_index;
    generate
        for (bend_voice_index=0; bend_voice_index<VOICE_COUNT;
             bend_voice_index=bend_voice_index+1) begin : g_expression_bend
            bend_freq_word u_bend (
                .clk(sys_clk), .rst_n(audio_rst_n),
                .base_freq_word(voice_freq_words[bend_voice_index*32 +:32]),
                .bend_q15(expression_bend_q15),
                .bent_freq_word(voice_freq_words_bent[bend_voice_index*32 +:32])
            );
        end
    endgenerate
    // Each instrument_voice applies its own envelope and velocity before mixing.
    // voice_gate must be the physical gate, not voice_gate | voice_active.
    wire [VOICE_COUNT-1:0] synth_voice_busy;
    wire synth_busy, synth_overrun, synth_alignment_error;
    poly_instrument_engine #(
        .VOICE_COUNT(VOICE_COUNT),
        .VOICES_PER_ENGINE(4),
        .MIX_HEADROOM_SHIFT(MIX_HEADROOM_SHIFT),
        .GUITAR_ENABLE(1)
    ) u_engine (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .sample_ce(sample_ce),

        .note_gate(voice_gate),
        .note_trigger(voice_trigger),
        .note_ids(voice_notes),
        .freq_words(voice_freq_words_bent),
        .velocities(voice_velocities),

        .timbre_sel(timbre_sel_engine),
        .custom_brightness(expression_brightness),

        .voice_active(voice_active),
        .voice_busy(synth_voice_busy),
        .busy(synth_busy),
        .overrun(synth_overrun),
        .alignment_error(synth_alignment_error),

        .sample_out(mixed_sample),
        .sample_valid(mixed_valid),
        .voice_samples_debug(),
        .voice_valid_debug()
    );
    wire vibrato_held;
    wire signed [15:0] vibrato_sample;
    wire vibrato_valid;
    wire vibrato_ready;
    wire vibrato_overrun;

    button_event #(
        .DEBOUNCE_CYCLES(250000), // 50MHz 下约5ms
        .PRESSED_LEVEL(1'b1)     // 按下为高电平
    ) u_vibrato_button (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .button_in(button_vibrato_s),
        .held(vibrato_held),
        .press_event(),
        .release_event()
    );

    // 测试模式入口：T18（音色键）+ U21（颤音键）同时长按 1.5 s。
    // 蓝牙入口走 bt_app_link 的 M,1，不经过这里的 bt_set，所以接 0。
    test_mode_control #(
        .HOLD_CYCLES(CLK_HZ * 3 / 2) // 1.5 s
    ) u_test_mode (
        .clk(sys_clk), .rst_n(rst_n),
        .timbre_held(timbre_held), .vibrato_held(vibrato_held),
        .key_entry_enable(!bt_game_running),
        .bt_set(1'b0), .bt_value(1'b0),
        .test_mode(test_mode_key)
    );

    // 测试模式下所有会改变频谱的强制信号集中在这里。
    // 没有 guitar_disable：吉他按 timbre_sel==7 选，音色被强制成 6 之后选不到。
    test_mode_policy #(
        .TEST_TIMBRE(3'd6)
    ) u_test_mode_policy (
        .test_mode(test_mode), .timbre_sel_in(timbre_sel),
        .timbre_sel_out(timbre_sel_engine),
        .fx_bypass(test_fx_bypass),
        .vibrato_disable(test_vibrato_disable),
        .freeze(test_freeze),
        .octave_disable(test_octave_disable),
        .autoplay_disable(test_autoplay_disable)
    );

    // F19 的本地跟弹入口已从本次构建移除（game_key_entry.v 仍保留在源码里）。
    // 原始按键仍直接送给 hdmi_view，用于演出/跟弹两页的翻页。

    audio_vibrato #(
        .SAMPLE_RATE(48000),
        .VIBRATO_RATE_MILLIHZ(6000), // 速度：6Hz
        .DEPTH_SAMPLES(24)          // 深度：默认约±22音分
    ) u_vibrato (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .sample_in(bt_audio_sample),
        .sample_in_valid(bt_audio_valid),
        .vibrato_enable((vibrato_held || bt_vibrato) && !test_vibrato_disable),
        .sample_in_ready(vibrato_ready),
        .sample_out(vibrato_sample),
        .sample_out_valid(vibrato_valid),
        .overrun(vibrato_overrun)
    );
    // ============================================================
    // 超声波测距 -> 距离处理 -> 钟声触发
    // ============================================================
    wire        ultrasonic_measurement_done;
    wire        ultrasonic_sample_done;
    wire        ultrasonic_valid;
    wire [15:0] ultrasonic_echo_us;
    wire [2:0]  ultrasonic_measured_status;
    wire [15:0] ultrasonic_filtered_mm;

    wire        bell_trigger;
    wire signed [15:0] bell_sample;
    wire bell_active;
    wire bell_sample_valid;
    wire bell_overrun;
    wire [15:0] bell_trigger_count;

    // HC-SR04 测距驱动：每 100 ms 测量一次。
    hcsr04_driver #(
        .CLK_HZ(CLK_HZ),
        .PERIOD_US(100000),
        .TRIG_US(12),
        .TIMEOUT_US(40000),
        .QUIET_US(200)
    ) u_ultrasonic_driver (
        .clk(sys_clk),
        .rst_n(audio_rst_n),

        .echo_async(ultrasonic_echo),
        .trig(ultrasonic_trig),

        .sample_done(ultrasonic_measurement_done),
        .echo_us(ultrasonic_echo_us),
        .status(ultrasonic_measured_status),
        .echo_level()
    );

    // 将回波时间转换为距离，并进行滤波。
    distance_process #(
        .CLK_HZ(CLK_HZ),
        .NEAR_MM(100),
        .FAR_MM(600),
        .SLEW_US(5000)
    ) u_ultrasonic_process (
        .clk(sys_clk),
        .rst_n(audio_rst_n),

        .measurement_done(ultrasonic_measurement_done),
        .measured_us(ultrasonic_echo_us),
        .measured_status(ultrasonic_measured_status),

        .sample_done(ultrasonic_sample_done),
        .valid(ultrasonic_valid),
        .filtered_mm(ultrasonic_filtered_mm),

        .status(),
        .echo_us(),
        .distance_mm(),
        .target(),
        .control(),
        .samples(),
        .bad_samples()
    );

    // 距离 <= 200 mm 时触发；
    // 距离 >= 250 mm 且静默期结束后重新允许触发。
    distance_trigger #(
        .CLK_HZ(CLK_HZ),
        .TRIGGER_MM(16'd200),
        .REARM_MM(16'd250),
        .REFRACTORY_US(400000)
    ) u_bell_trigger (
        .clk(sys_clk),
        .rst_n(audio_rst_n),

        .measurement_done(ultrasonic_sample_done),
        .valid(ultrasonic_valid),
        .distance_mm(ultrasonic_filtered_mm),

        .trigger(bell_trigger),
        .armed()
    );

    // 独立钟声音源，不占用琴键声部分配器。
    bell_voice #(
        .SAMPLE_HZ(SAMPLE_RATE),
        .GAIN_Q15(16'd8192),
        .PARALLEL_PARTIALS(1),
        .SELF_TEST_ON_BOOT(1) // 首次先听自检，验证后改成0
    ) u_bell (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .sample_ce(sample_ce),
        .trigger(bell_trigger),
        .sample(bell_sample),
        .active(bell_active),
        .sample_valid(bell_sample_valid),
        .overrun(bell_overrun),
        .trigger_count(bell_trigger_count)
    );

    wire signed [15:0] mixed_with_bell;
    wire mixed_with_bell_valid;

    audio_bell_mix u_bell_mix (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .main_sample(vibrato_sample),
        .bell_sample(bell_sample),
        .main_valid(vibrato_valid),
        .sample_out(mixed_with_bell),
        .sample_valid(mixed_with_bell_valid)
    );
    wire volume_up;
    wire volume_down;
    wire [6:0] master_volume;

    // 编码器旋转方向识别，内部包含同步和滤波。
    quadrature_input #(
        .FILTER_CYCLES(2500),     // 50MHz 下约 50us
        .TRANSITIONS_PER_STEP(4), // 沿用仓库测试模块的设置
        .REVERSE(0)              // 方向反了就改成1
    ) u_volume_encoder (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .a(enc_a),
        .b(enc_b),

        .ab(),
        .step_up(volume_up),
        .step_down(volume_down),
        .position(),
        .up_count(),
        .down_count(),
        .invalid_count()
    );

    // 正转增加，反转减小。
    volume_control #(
        .DEFAULT_VOLUME(7'd96),
        .VOLUME_STEP(7'd4)        // 调小更精细，调大变化更快
    ) u_volume_control (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .volume_up(volume_up),
        .volume_down(volume_down),
        .master_volume(master_volume),
        .ext_set(bt_v_set),
        .ext_value(bt_v_value),
        .src(volume_src)
    );

    wire signed [15:0] fx_sample_l;
    wire signed [15:0] fx_sample_r;
    wire fx_valid;
    wire fx_ready;
    wire [1:0] effect_mode;
    wire fx_next_event;
    wire fx_bypass_event;

    // 参数回读的有效值：测试模式/跟弹的强制项在这里覆盖
    assign eff_timbre = test_mode ? 3'd6 : timbre_sel;
    assign eff_timbre_src = test_mode ? 2'd2 : timbre_src;
    assign eff_octave = test_mode ? 4'sd0 : lcd_octave_offset[3:0];
    assign eff_octave_src = (test_mode || bt_game_running) ? 2'd2 : octave_src;
    assign eff_vibrato = test_mode ? 1'b0 : (vibrato_held || bt_vibrato);
    assign eff_vibrato_src = test_mode ? 2'd2 :
                             bt_vibrato ? 2'd1 :
                             vibrato_held ? 2'd0 : 2'd2;

    // Effects-mode key: off -> delay -> reverb -> chorus -> off.
    // AB13 is EX_KEY.1; same wiring as the other keys (internal pull-down,
    // pressed = high), verified on board for T18/U21/T21/Y21.
    button_event #(
        .DEBOUNCE_CYCLES(250000),
        .PRESSED_LEVEL(1'b1)
    ) u_fx_button (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .button_in(button_fx_s),
        .held(), .press_event(fx_next_event), .release_event()
    );
    button_event #(
        .DEBOUNCE_CYCLES(250000), // 50MHz下消抖5ms
        .PRESSED_LEVEL(1'b1)     // 按下为高
    ) u_fx_bypass_button (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .button_in(button_fx_bypass_s),
        .held(),
        .press_event(fx_bypass_event),
        .release_event()
    );

    // The synth is mono, so both effect inputs start from the same vibrato
    // sample.  Delay/reverb/chorus then create the stereo difference.
    //
    // Shared ADC channels 12/13/14 control brightness/bend/wet respectively.
    audio_effects_v2 #(
        .DATA_W(16),
        .INIT_CLOCKS(32768)
    ) u_effects (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .sample_en(mixed_with_bell_valid),
        .audio_in_l(mixed_with_bell),
        .audio_in_r(mixed_with_bell),
        .audio_out_l(fx_sample_l),
        .audio_out_r(fx_sample_r),
        .sample_valid(fx_valid),
        .fx_ready(fx_ready),
        .effect_mode(effect_mode),
        .next_event(fx_next_event),
        .bypass_toggle(fx_bypass_event),
        .fx_wet_position(expression_wet),
        .fx_wet_valid(expression_wet_valid),
        .fx_wet_strobe(expression_wet_strobe),
        .ext_set(bt_f_set), .ext_value(bt_f_value), .force_bypass(test_fx_bypass),
        .bypass_set(fxb_set), .bypass_val(fxb_val),
        .selected_mode(fx_selected_mode), .bypass_state(fx_bypass_state),
        .mode_src(fx_mode_src), .bypass_src(fx_bypass_src)
    );
    wire hdmi_score_valid, hdmi_score_ready;
    wire [687:0] hdmi_autoplay_state;

    hdmi_twinkle_score u_hdmi_score (
        .clk(sys_clk),
        .rst_n(rst_n),
        .autoplay_playing(led_guide_mode),
        .autoplay_song(autoplay_song),
        .autoplay_tick(autoplay_tick),
        .autoplay_beat(autoplay_beat),
        .autoplay_keys(led_guide_keys),
        .octave_offset(lcd_octave_offset),
        .state_ready(hdmi_score_ready),
        .state_valid(hdmi_score_valid),
        .state_data(hdmi_autoplay_state)
    );

    // HDMI 跟弹页已从本次构建移除（hdmi_game_score.v 仍保留在源码里）。
    // BT 跟弹游戏照常运行，HDMI 只保留普通演奏/小星星谱面。
    wire [687:0] hdmi_score_state = hdmi_autoplay_state;

    // 下载曲播放时强制回普通演奏页：小星星谱面只对应内置曲 1。
    wire hdmi_force_performance = led_guide_mode && (autoplay_song == 4'd8);

    wire signed [15:0] volume_sample_l;
    wire signed [15:0] volume_sample_r;
    wire volume_valid;

    hdmi_view #(.SAMPLE_RATE_HZ(SAMPLE_RATE)) u_hdmi (
        .sys_clk(sys_clk),
        .sys_rst_n(rst_n),
        .sample_valid(volume_valid),
        .sample_l(volume_sample_l),
        .sample_r(volume_sample_r),
        .tmds_clk_p(tmds_clk_p),
        .tmds_clk_n(tmds_clk_n),
        .tmds_d_p(tmds_d_p),
        .tmds_d_n(tmds_d_n),
        .button_hdmi_s(button_hdmi_s),
        .guide_state_valid(hdmi_score_valid),
        .guide_state(hdmi_score_state),
        .guide_state_ready(hdmi_score_ready),
        .force_guide(1'b0),
        .force_performance(hdmi_force_performance),
        .guide_mode()
    );

    // 效果器之后调整总音量，左右共用同一个音量值。
    audio_gain_stereo u_audio_gain (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .sample_in_l(fx_sample_l),
        .sample_in_r(fx_sample_r),
        .sample_in_valid(fx_valid),
        .master_volume(master_volume),
        .sample_out_l(volume_sample_l),
        .sample_out_r(volume_sample_r),
        .sample_out_valid(volume_valid)
    );
    music_pt8211_tx_stereo #(.CLK_HZ(CLK_HZ), .SAMPLE_RATE(SAMPLE_RATE)) u_dac (
        .clk(sys_clk), .rst_n(audio_rst_n), .sample_ce(sample_ce),
        .idata_l(volume_sample_l), .idata_r(volume_sample_r),
        .idata_valid(volume_valid),
        .bck(HP_BCK), .ws(HP_WS), .din(HP_DIN)
    );

    // 触摸到 DAC 的延迟测量，结果跟在 MUSIC 状态行的 LAT 字段后面。
    wire [19:0] lat_capture, lat_alloc, lat_synth, lat_fx, lat_total;
    wire [19:0] lat_min, lat_max;
    wire [31:0] lat_sum;
    wire [15:0] lat_count;
    latency_probe #(.CLK_HZ(CLK_HZ), .TIMEOUT_US(20)) u_latency (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .touch_on(key_on),
        .capture_on(velocity_key_on),
        .voice_alloc(|voice_trigger),
        .synth_valid(mixed_valid),
        .dac_valid(volume_valid),
        .lat_capture(lat_capture), .lat_alloc(lat_alloc),
        .lat_synth(lat_synth), .lat_fx(lat_fx), .lat_total(lat_total),
        .lat_min(lat_min), .lat_max(lat_max),
        .lat_sum(lat_sum), .lat_count(lat_count), .lat_valid()
    );

    // Existing status_rgb is timed for 50 MHz; GRB byte order, low brightness.
    // Red=fault, blue=initializing, green=ready, purple=key held.
    
    wire led_sensor_ok = sensor_ready && !sensor_error;

    wire [23:0] strip_status_grb = sensor_error ? 24'h000800 :
        !sensor_ready ? 24'h000008 :
        led_guide_mode ? 24'h000008 : 24'h080000;
    wire        strip_guide_mode = bt_game_running ? bt_guide_enable    : led_guide_mode;
    wire [11:0] strip_guide_keys = bt_game_running ? bt_game_guide_keys : led_guide_keys;
    music_note_strip #(
        .LEDS_PER_KEY(1),
        .TRAIL_PIXELS(0),
        .PIX_MAP(48'h67584932A1B0)
    ) u_note_strip (
        .clk(sys_clk),
        .rst_n(rst_n),
        .guide_mode(strip_guide_mode),
        .guide_keys(led_sensor_ok ? strip_guide_keys : 12'd0),
        .live_keys(led_sensor_ok ? key_gate : 12'd0),
        .status_grb(strip_status_grb),
        .pin(rgb_out),
        .game_mode(bt_game_running)
    );
        music_lcd_status #(
            .CLK_HZ(CLK_HZ),
            .SPI_HALF_CYCLES(4),
            .VOICE_COUNT(VOICE_COUNT),
            .BASE_NOTE(BASE_NOTE)
        ) u_lcd (
            .clk(sys_clk),
            .rst_n(rst_n),
            .master_volume(master_volume),
            .fx_wet_position(expression_wet),
            .fx_wet_valid(expression_wet_valid),
            .fx_wet_strobe(expression_wet_strobe),
            .key_gate(key_gate),
            .timbre_sel(timbre_sel_engine),
            .octave_offset(lcd_octave_offset),
            .effect_mode(effect_mode),
            .vibrato_held(vibrato_held),
            .bend_q15(expression_bend_q15),
            .voice_active(voice_active),
            .auto_play(1'b0),
            .hdmi_scene(1'b0),
            .hdmi_scene_valid(1'b0),
            .lcd_sclk(lcd_sclk),
            .lcd_mosi(lcd_mosi),
            .lcd_cs_n(lcd_cs_n),
            .lcd_dc(lcd_dc),
            .lcd_rst_n(lcd_rst_n),
            .lcd_bl(lcd_bl),
            .initialized(),
            .region_done(),
            .updates()
        );
    music_status_report #(.CLK_HZ(CLK_HZ), .EXTENDED_DIAG(1)) u_report (
        .clk(sys_clk), .rst_n(rst_n),
        .ready(sensor_ready), .error(sensor_error),
        .error_code(sensor_error_code), .touch(touch_state),
        .irq_n(irq_sync[1]),
        .error_count(sensor_error_count),
        .recovery_count(sensor_recovery_count),
        .last_error_code(sensor_last_error_code),
        .last_error_register(sensor_last_error_register),
        .tx(uart_tx_out),
        .pressure_raw(adc_raw_values[167:0]),
        .pressure_mapped(adc_pressure_value),
        .key_velocity(velocity_key_values),
        .pressure_valid(adc_pressure_valid),
        .velocity_fallback(velocity_fallback_used),
        .pressure_overrange(adc_channel_overrange[11:0]),
        .captured_samples(velocity_captured_samples),.zero_peak(velocity_zero_peak),
        .adc_slot_cycles(adc_last_slot_cycles),.adc_round_cycles(adc_last_round_cycles),
        .adc_timeout_count(adc_timeout_count),.pressure_stale(adc_channel_stale[11:0]),
        .pipeline_errors({synth_alignment_error,synth_overrun,
                          adc_processing_overrun,allocator_fifo_overflow}),
        .lat_capture(lat_capture),.lat_alloc(lat_alloc),.lat_synth(lat_synth),
        .lat_fx(lat_fx),.lat_total(lat_total),.lat_min(lat_min),.lat_max(lat_max),
        .lat_sum(lat_sum),.lat_count(lat_count)
    );

`ifndef SYNTHESIS
    initial begin
        if(ADC_SLIDER_PERIOD_US<1 || VELOCITY_CAPTURE_US<1 || MIN_ONSET_VELOCITY<1 || FIXED_VELOCITY<MIN_ONSET_VELOCITY)
            $fatal(1,"Invalid onset parameters");
        if (VOICE_COUNT < 1 || VOICE_COUNT > 32 ||
            (VOICE_COUNT & (VOICE_COUNT-1)) != 0)
            $fatal(1, "VOICE_COUNT must be 1/2/4/8/16/32");

    end
`endif
endmodule


