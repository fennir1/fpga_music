`timescale 1ns/1ps
// ============================================================================
// MPR121 -> 12 keys -> VOICE_COUNT voices -> square + velocity + ADSR -> PT8211.
// Target: Tang Mega 138K NEO Dock 31004, external 50 MHz on V22.
// Main source snapshot: 86ab3dce1fc79ff9641aa8c3dc00192ee5edf02c.
// All internal sequential logic uses sys_clk; HP_BCK is an output, NOT a clock.
// No Gowin_OSC/PLL/CLKDIV IP required. Also add the ADC15 package RTL/reuse.
// Fractional clock enable gives AVERAGE Fs=48000, BCK=1.536 MHz at 50 MHz.
// BCK half-period is 16 or 17 sys_clk cycles (320/340 ns); this has clock jitter.
// This is a first integration implementation, not a low-jitter audio clock source.
// PT8211 uses 16-bit LSB/right-justified words, NOT standard I2S one-bit delay.
// Mono synth feeds stereo effects. PA_EN is LOW for amplifier ON.
//
// One MPR121, ADDR=GND (0x5A). Capture per-key peak velocity at onset.
// One shared ADC: 12 pressure channels + one rotating slider per round.
// Velocity is latched after 2ms; pressure changes do not retrigger ADSR.
// ELE0..11 -> MIDI BASE_NOTE..BASE_NOTE+11. Default C4..B4.
// Existing audio_drive.v / poly_voice_square.v remain unchanged but unused here.
// This top integrates ADSR before mixing; the old mixer has no envelope input.
// 2026-10-25: sequential voice allocator replaces the long combinational chain.
// ============================================================================
module top #(
    parameter integer BT_BAUD = 9600,
    parameter integer VOICE_COUNT = 32,       // power of two: 1/2/4/8/16/32
    parameter integer BASE_NOTE = 60,
    parameter integer FIXED_VELOCITY = 96,
    parameter [6:0]   CUSTOM_BRIGHTNESS = 7'd96,
    // These legacy calibration parameters now apply to brightness channel 12.
    parameter [13:0]  SLIDER_LOW_CODE = 14'd0,
    parameter [13:0]  SLIDER_HIGH_CODE = 14'd1572,
    parameter integer SLIDER_REVERSE = 0
)(
    input wire bt_rx,
    output wire bt_tx,
    input  wire sys_clk,
    input  wire key_reset_n, // AA13, active LOW. Not old active-high rst/F4.
    inout  wire mpr_scl,
    inout  wire mpr_sda,
    input  wire mpr_irq_n,   // observed only; mpr121_ctrl polls, does not use IRQ
    input wire button_vibrato_s,
    input wire button_timbre_s,  // T18
    input wire button_octave_up_s,    // T21：升八度
    input wire button_octave_down_s,  // Y21：降八度
    input wire button_fx_s, 
    input wire button_fx_bypass_s,
    input wire enc_a, // 接编码器 CLK
    input wire enc_b, // 接编码器 DT
    input wire [14:0] sensor_adc_p,
    input wire [14:0] sensor_adc_n,
    output wire HP_BCK,
    output wire HP_WS,
    output wire HP_DIN,
    output wire PA_EN,
    output wire rgb_out,
    output wire uart_tx_out,
    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_d_p,
    output wire [2:0] tmds_d_n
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
    wire [83:0] key_notes, key_velocities, bt_key_notes;
    wire t_set,v_set,o_set,f_set,b_set,m_set,l_set,key_modified;
    wire [2:0] t_val; wire [6:0] v_val; wire signed [3:0] o_val;
    wire [1:0] f_val,performance_mode; wire b_val,m_val,l_val,game_running;
    reg bt_vibrato, guide_enable;
    // 测试模式：入口在 test_mode_control，强制策略在 test_mode_policy。
    wire test_mode;
    wire timbre_held;
    wire [2:0] timbre_sel_engine;
    wire test_fx_bypass, test_vibrato_disable, test_freeze;
    wire test_octave_disable, test_autoplay_disable, test_guitar_disable;
    always @(posedge sys_clk or negedge rst_n) begin
        if(!rst_n) begin bt_vibrato<=0;guide_enable<=1;end
        else begin
            if(b_set) bt_vibrato<=b_val;
            if(l_set) guide_enable<=l_val;
        end
    end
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

    // 接在 mapper 与 allocator 之间。
    octave_control #(
        .MIN_OCTAVE(-2),
        .MAX_OCTAVE(2),
        .DEFAULT_OCTAVE(0)
    ) u_octave_control (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .up_event(octave_up_press && !game_running && !test_octave_disable),
        .down_event(octave_down_press && !game_running && !test_octave_disable),
        .note_ids_in(bt_key_notes),
        // 测试模式强制八度归零，避免高分音超过 0.45*Fs 被引擎关掉。
        .ext_set(o_set | test_octave_disable),
        .ext_value(test_octave_disable ? 4'sd0 : o_val),
        .note_ids_out(octave_key_notes),
        .octave_offset(),
        .octave_changed(),
        .at_min(),
        .at_max(),
        .note_valid(octave_note_valid),
        .range_error()
    );
    // Collect the peak NEW pressure sample during the 2ms onset window,
    // then latch velocity. No sample in time: use FIXED_VELOCITY.
    // Total touch-to-audio latency <5ms still requires hardware measurement.
    localparam integer VELOCITY_CAPTURE_CYCLES = CLK_HZ / 500;
    wire [83:0] adc_pressure_value;
    wire [11:0] adc_pressure_valid, adc_pressure_updated;
    wire [20:0] adc_slider_position;
    wire [2:0] adc_slider_valid;
    wire [11:0] velocity_key_gate, velocity_key_on;
    wire [83:0] velocity_key_values;
    wire velocity_event_valid;
    wire [11:0] velocity_capture_busy, velocity_fallback_used;
    wire [15:0] adc_timeout_count;
    wire [31:0] adc_last_slot_cycles, adc_last_round_cycles;
    wire [14:0] adc_channel_valid, adc_channel_overrange, adc_channel_stale;
    wire [209:0] adc_raw_values;
    wire adc_processing_overrun;

    adc15_bank2 #(
        .CLK_HZ(CLK_HZ), .SLIDER_DECIMATE(1), .PRIORITY_ENABLE(1),
        .STALE_MS(100),
        // PLACEHOLDERS: calibrate each sensor; channel0 is the low slice.
        .LOW_CODES({{2{14'd0}}, SLIDER_LOW_CODE, {12{14'd0}}}),
        .HIGH_CODES({{2{14'd1572}}, SLIDER_HIGH_CODE, {12{14'd2047}}}),
        .PRESS_ON_CODES({12{14'd32}}),
        .PRESS_OFF_CODES({12{14'd16}}),
        .REVERSE_MASK({2'b00, (SLIDER_REVERSE != 0), 12'b0})
    ) u_adc15 (
        .clk(sys_clk), .rst_n(rst_n),
        .adc_p(sensor_adc_p), .adc_n(sensor_adc_n),
        .key_on(key_on & octave_note_valid),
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
    velocity_bank #(
        .KEYS(12), .CLK_HZ(CLK_HZ),
        .CAPTURE_CYCLES(VELOCITY_CAPTURE_CYCLES),
        // Require a NEW conversion for onset. No pre-touch zero seeds.
        .PRE_CAPTURE_CYCLES(0), .DEFAULT_VELOCITY(FIXED_VELOCITY),
        .MIN_VELOCITY(7'd1)
    ) u_velocity_bank (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .key_gate_in(key_gate), .key_on_in(key_on),
        .pressure_value(adc_pressure_value), .pressure_valid(adc_pressure_valid),
        .pressure_updated(adc_pressure_updated),
        .key_gate_out(velocity_key_gate), .key_on_out(velocity_key_on),
        .event_valid(velocity_event_valid), .key_velocities(velocity_key_values),
        .capture_busy(velocity_capture_busy), .fallback_used(velocity_fallback_used)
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
        .brightness(expression_brightness), .bend_q15(expression_bend_q15),
        .fx_wet_position(expression_wet), .fx_wet_valid(expression_wet_valid),
        .fx_wet_strobe(expression_wet_strobe)
    );
    wire [11:0] seq_gate,seq_on,seq_off,mix_gate,mix_on,final_gate,final_on;
    wire [83:0] seq_notes,seq_vels,mix_notes,mix_vels,final_notes,final_vels;
    wire mix_valid,final_valid,run,song_end; wire [3:0] song_sel;
    wire [15:0] tick_pos;wire [5:0] beat_pos;
    wire [7:0] remote_gate,remote_on,remote_off;
    wire [55:0] remote_notes,remote_vels;
    wire [11:0] guide_mask;wire [3:0] guide_next_key;
    wire signed [15:0] drum_sample;wire drum_valid;
    reg [11:0] final_gate_d;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n) final_gate_d<=0;else final_gate_d<=final_gate;
    bt_top #(.CLK_HZ(CLK_HZ),.BAUD(BT_BAUD),.BASE_NOTE(BASE_NOTE)) u_bt (
        .clk(sys_clk),.rst_n(rst_n),.sample_ce(sample_ce),.bt_rx(bt_rx),.bt_tx(bt_tx),
        .ext_song_sel(4'd0),.ext_auto_play(1'b0),.ext_restart(1'b0),
        .physical_pad_on(velocity_key_on[2:0]),.physical_on(velocity_key_on & velocity_note_allowed),.effective_key_notes(octave_key_notes),.physical_velocities(velocity_key_values),
        .test_mode(test_mode),.performance_mode(performance_mode),.game_running(game_running),
        .guide_mask(guide_mask),.guide_next_key(guide_next_key),
        .remote_gate(remote_gate),.remote_on(remote_on),.remote_off(remote_off),
        .remote_notes(remote_notes),.remote_velocities(remote_vels),.drum_sample(drum_sample),.drum_valid(drum_valid),
        .ext_on(final_on),.ext_off(final_gate_d & ~final_gate),.ext_notes(final_notes),.ext_vels(final_vels),
        .seq_gate(seq_gate),.seq_on(seq_on),.seq_off(seq_off),.seq_notes(seq_notes),.seq_vels(seq_vels),
        .song_sel(song_sel),.run(run),.tick_pos(tick_pos),.beat_pos(beat_pos),.song_end(song_end),
        .key_notes(bt_key_notes),.key_table_modified(key_modified),
        .t_set(t_set),.t_val(t_val),.v_set(v_set),.v_val(v_val),.o_set(o_set),.o_val(o_val),
        .f_set(f_set),.f_val(f_val),.b_set(b_set),.b_val(b_val),.m_set(m_set),.m_val(m_val),.l_set(l_set),.l_val(l_val)
    );
    // 复杂曲（曲目号 4、5）自动演奏与实体手弹互斥。
    // note_merge 的规则是"手指按住的键优先"，对单旋律够用，但复杂曲里同一个
    // 槽位随时可能换音，手指一按就会把自动音顶掉，松手又交还回去，听起来
    // 是断的。第一版直接把触摸那一路在复杂曲播放期间屏蔽掉：
    //   - gate/on 掩成 0，merge 里只剩音序器一路；
    //   - key_event_valid 也掩掉，免得每 2 ms 的触摸批次在音序器批次旁边
    //     多打一次 event_valid，占掉 allocator 唯一的待处理槽。
    // run 落下（停止、曲终、切到别的曲目）就恢复手弹。屏蔽期间按下的键
    // 松开再按才有声，不会卡音。
    wire poly_playing = ((song_sel == 4'd4) || (song_sel == 4'd5)) && run;
    wire [11:0] merge_key_gate  = velocity_key_gate & velocity_note_allowed & {12{~poly_playing}};
    wire [11:0] merge_key_on    = velocity_key_on   & velocity_note_allowed & {12{~poly_playing}};
    wire        merge_key_valid = velocity_event_valid & ~poly_playing;

    note_merge u_merge (
        .clk(sys_clk),.rst_n(audio_rst_n),.auto_play(run && !game_running && performance_mode==0 && !test_autoplay_disable),
        .key_gate(merge_key_gate),.key_on(merge_key_on),
        .key_notes(velocity_key_notes),.key_velocities(velocity_key_values),.key_event_valid(merge_key_valid),
        .seq_gate(seq_gate),.seq_on(seq_on),.seq_notes(seq_notes),.seq_vels(seq_vels),
        .mix_gate(mix_gate),.mix_on(mix_on),.mix_notes(mix_notes),.mix_velocities(mix_vels),.mix_event_valid(mix_valid)
    );
    reg drum_mode_d;
    always @(posedge sys_clk or negedge audio_rst_n) if(!audio_rst_n) drum_mode_d<=0;else drum_mode_d<=(performance_mode==2);
    performance_router u_router (
        .clk(sys_clk),.rst_n(audio_rst_n),.remote_select(performance_mode==1),
        .original_valid(mix_valid || (drum_mode_d != (performance_mode==2))),
        .original_gate(performance_mode==2 ? 12'd0 : mix_gate),.original_on(performance_mode==2 ? 12'd0 : (drum_mode_d ? mix_gate : mix_on)),
        .original_notes(mix_notes),.original_velocities(mix_vels),
        .remote_gate(remote_gate),.remote_on(remote_on),.remote_off(remote_off),.remote_notes(remote_notes),.remote_velocities(remote_vels),
        .event_valid(final_valid),.key_gate(final_gate),.key_on(final_on),.key_notes(final_notes),.key_velocities(final_vels),.event_overflow()
    );
    wire [VOICE_COUNT-1:0] voice_gate, voice_trigger, voice_active;
    wire [VOICE_COUNT*7-1:0] voice_notes, voice_velocities;
    music_voice_allocator #(
        .VOICE_COUNT(VOICE_COUNT)
    ) u_allocator (
        .clk(sys_clk),
        .rst_n(audio_rst_n),

        .event_valid(final_valid),
        .key_gate(final_gate), .key_on(final_on), .key_notes(final_notes), .key_velocities(final_vels),

        .env_active(voice_active),
        .voice_gate(voice_gate),
        .voice_trigger(voice_trigger),
        .voice_notes(voice_notes),
        .voice_velocities(voice_velocities)
    );

    wire sample_ce;
    wire signed [15:0] mixed_sample;
    wire mixed_valid;
    wire timbre_press;
    wire [2:0] timbre_sel;
    button_event #(
        .DEBOUNCE_CYCLES(250000),
        .PRESSED_LEVEL(1'b1)
    ) u_timbre_button (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .button_in(button_timbre_s),
        .held(timbre_held), .press_event(timbre_press), .release_event()
    );
    timbre_control #(.DEFAULT_TIMBRE(3'd0), .ENABLE_GUITAR(1)) u_timbre_control (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .timbre_press(timbre_press), .ext_set(t_set), .ext_value(t_val), .timbre_sel(timbre_sel)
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
    poly_voice_square #(.VOICE_COUNT(VOICE_COUNT),.VOICES_PER_ENGINE(4)) u_engine (
        .clk(sys_clk), .rst_n(audio_rst_n && performance_mode!=2), .sample_ce(sample_ce),
        .note_gate(voice_gate), .note_trigger(voice_trigger),
        .freq_words(voice_freq_words_bent), .velocities(voice_velocities),
        .timbre_sel(timbre_sel_engine), .custom_brightness(expression_brightness),
        .voice_active(voice_active), .voice_busy(synth_voice_busy),
        .busy(synth_busy), .overrun(synth_overrun),
        .alignment_error(synth_alignment_error),
        .sample_out(mixed_sample), .sample_valid(mixed_valid),
        .voice_samples_debug(), .voice_valid_debug()
    );
    wire signed [15:0] guitar_sample, performance_sample;
    wire guitar_valid, performance_valid;
    wire [7:0] guitar_active,guitar_gate,guitar_trigger;
    wire [55:0] guitar_notes,guitar_velocities;
    wire guitar_rst_n=audio_rst_n && timbre_sel==7 && !test_guitar_disable && performance_mode!=2;
    music_voice_allocator #(.VOICE_COUNT(8)) u_guitar_allocator (
        .clk(sys_clk),.rst_n(guitar_rst_n),.event_valid(final_valid),
        .key_gate(final_gate),.key_on(final_on),.key_notes(final_notes),.key_velocities(final_vels),
        .env_active(guitar_active),.voice_gate(guitar_gate),.voice_trigger(guitar_trigger),
        .voice_notes(guitar_notes),.voice_velocities(guitar_velocities)
    );
    guitar_engine #(.STRINGS(8)) u_guitar (
        .clk(sys_clk),.rst_n(guitar_rst_n),.sample_ce(sample_ce),
        .voice_gate(guitar_gate),.voice_trigger(guitar_trigger),.voice_notes(guitar_notes),.voice_velocities(guitar_velocities),
        .sample_out(guitar_sample),.sample_valid(guitar_valid),.string_active(guitar_active)
    );
    feature_audio_mix u_feature_audio (
        .drum_mode(performance_mode==2),
        .music_sample(timbre_sel==7 && !test_guitar_disable ? guitar_sample : mixed_sample),
        .music_valid(timbre_sel==7 && !test_guitar_disable ? guitar_valid : mixed_valid),
        .drum_sample(drum_sample),.drum_valid(drum_valid),.sample_out(performance_sample),.sample_valid(performance_valid)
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

    // 测试模式入口：组合键（T18+U21 长按）与蓝牙 M 命令统一在这里锁存。
    // 用 rst_n 而不是 audio_rst_n：M,1 可能在传感器 ready 之前就到达。
    test_mode_control #(
        .HOLD_CYCLES(CLK_HZ * 3 / 2) // 1.5 s
    ) u_test_mode (
        .clk(sys_clk), .rst_n(rst_n),
        .timbre_held(timbre_held), .vibrato_held(vibrato_held),
        .key_entry_enable(!game_running && performance_mode==0),
        .bt_set(m_set), .bt_value(m_val),
        .test_mode(test_mode)
    );

    // 测试模式下所有会改变频谱的强制信号集中在这里。
    test_mode_policy #(
        .TEST_TIMBRE(3'd6)
    ) u_test_mode_policy (
        .test_mode(test_mode), .timbre_sel_in(timbre_sel),
        .timbre_sel_out(timbre_sel_engine),
        .fx_bypass(test_fx_bypass),
        .vibrato_disable(test_vibrato_disable),
        .freeze(test_freeze),
        .octave_disable(test_octave_disable),
        .autoplay_disable(test_autoplay_disable),
        .guitar_disable(test_guitar_disable)
    );

    audio_vibrato #(
        .SAMPLE_RATE(48000),
        .VIBRATO_RATE_MILLIHZ(6000), // 速度：6Hz
        .DEPTH_SAMPLES(24)          // 深度：默认约±22音分
    ) u_vibrato (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .sample_in(performance_sample),
        .sample_in_valid(performance_valid),
        .vibrato_enable((vibrato_held || bt_vibrato) && !test_vibrato_disable),
        .sample_in_ready(vibrato_ready),
        .sample_out(vibrato_sample),
        .sample_out_valid(vibrato_valid),
        .overrun(vibrato_overrun)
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
        .ext_set(v_set), .ext_value(v_val)
    );

    wire signed [15:0] fx_sample_l;
    wire signed [15:0] fx_sample_r;
    wire fx_valid;
    wire fx_ready;
    wire [1:0] effect_mode;
    wire fx_next_event;
    wire fx_bypass_event;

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
        .sample_en(vibrato_valid),
        .audio_in_l(vibrato_sample),
        .audio_in_r(vibrato_sample),
        .audio_out_l(fx_sample_l),
        .audio_out_r(fx_sample_r),
        .sample_valid(fx_valid),
        .fx_ready(fx_ready),
        .effect_mode(effect_mode),
        .next_event(fx_next_event),
        .ext_set(f_set), .ext_value(f_val), .force_bypass(test_fx_bypass),
        .bypass_toggle(fx_bypass_event),
        .fx_wet_position(expression_wet),
        .fx_wet_valid(expression_wet_valid),
        .fx_wet_strobe(expression_wet_strobe)
    );
    hdmi_view #(.SAMPLE_RATE_HZ(SAMPLE_RATE)) u_hdmi (
        .sys_clk(sys_clk),
        .sys_rst_n(rst_n),
        .sample_valid(volume_valid),
        .sample_l(volume_sample_l),
        .sample_r(volume_sample_r),
        .tmds_clk_p(tmds_clk_p),
        .tmds_clk_n(tmds_clk_n),
        .tmds_d_p(tmds_d_p),
        .tmds_d_n(tmds_d_n)
    );

    wire signed [15:0] volume_sample_l;
    wire signed [15:0] volume_sample_r;
    wire volume_valid;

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

    // Existing status_rgb is timed for 50 MHz; GRB byte order, low brightness.
    // Red=fault, blue=initializing, green=ready, purple=key held.
    
    wire [23:0] rgb_color = sensor_error ? 24'h000800 :
        !sensor_ready ? 24'h000008 :
        (|key_gate) ? 24'h000808 : 24'h080000;
    // LED mapping follows actual effective key pitches, including customized tables.
    reg [11:0] mapped_guide; integer led_key,seq_slot;
    always @(*) begin
        mapped_guide=0;
        for(led_key=0;led_key<12;led_key=led_key+1)
            for(seq_slot=0;seq_slot<12;seq_slot=seq_slot+1)
                if(seq_gate[seq_slot] && seq_notes[seq_slot*7 +:7]==octave_key_notes[led_key*7 +:7]) mapped_guide[led_key]=1;
    end
    // Snapshot guide selection before color generation and serial-frame loading.
    // This removes the game ROM -> pitch match -> LED color -> shift-register path.
    reg [11:0] led_seq_gate;
    always @(posedge sys_clk or negedge rst_n) begin
        if(!rst_n) led_seq_gate<=0;
        else led_seq_gate<=game_running ? guide_mask : (mapped_guide & {12{guide_enable && run && performance_mode==0}});
    end
    // 有谱面/游戏指引时灯带点"该按的键"（蓝），否则点"手按住的键"（绿）。
    // 键号到灯带像素的蛇形映射在 music_note_strip 的 PIX_MAP 里。
    wire led_guide_mode = game_running || (run && guide_enable && performance_mode==0);
    music_note_strip u_guide (
        .clk(sys_clk),.rst_n(rst_n),.guide_mode(led_guide_mode),
        .live_keys(key_gate),.guide_keys(led_seq_gate),
        .status_grb(rgb_color),.pin(rgb_out)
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
        .tx(uart_tx_out)
    );

`ifndef SYNTHESIS
    initial begin
        if (VOICE_COUNT < 1 || VOICE_COUNT > 32 ||
            (VOICE_COUNT & (VOICE_COUNT-1)) != 0)
            $fatal(1, "VOICE_COUNT must be 1/2/4/8/16/32");

    end
`endif
endmodule

