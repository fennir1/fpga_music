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
    parameter integer VOICE_COUNT = 32,       // power of two: 1/2/4/8/16/32
    parameter integer BASE_NOTE = 60,
    parameter integer FIXED_VELOCITY = 96,
    parameter [6:0]   CUSTOM_BRIGHTNESS = 7'd96,
    // These legacy calibration parameters now apply to brightness channel 12.
    parameter [13:0]  SLIDER_LOW_CODE = 14'd0,
    parameter [13:0]  SLIDER_HIGH_CODE = 14'd1572,
    parameter integer SLIDER_REVERSE = 0
)(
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
        .up_event(octave_up_press),
        .down_event(octave_down_press),
        .note_ids_in(key_notes),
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
    wire test_mode;
    wire [2:0] timbre_sel_engine;
    wire fx_bypass, vibrato_disable;
    slider_controls #(
        .CLK_HZ(CLK_HZ), .BRIGHTNESS_DEFAULT(CUSTOM_BRIGHTNESS)
    ) u_slider_controls (
        .clk(sys_clk), .rst_n(audio_rst_n), .freeze(test_mode),
        .timbre_pos(adc_slider_position[0 +:7]), .timbre_valid(adc_slider_valid[0]),
        .bend_pos(adc_slider_position[7 +:7]), .bend_valid(adc_slider_valid[1]),
        .wet_pos(adc_slider_position[14 +:7]), .wet_valid(adc_slider_valid[2]),
        .brightness(expression_brightness), .bend_q15(expression_bend_q15),
        .fx_wet_position(expression_wet), .fx_wet_valid(expression_wet_valid),
        .fx_wet_strobe(expression_wet_strobe)
    );
    wire [VOICE_COUNT-1:0] voice_gate, voice_trigger, voice_active;
    wire [VOICE_COUNT*7-1:0] voice_notes, voice_velocities;
    music_voice_allocator #(
        .VOICE_COUNT(VOICE_COUNT)
    ) u_allocator (
        .clk(sys_clk),
        .rst_n(audio_rst_n),

        .event_valid(velocity_event_valid),
        .key_gate(velocity_key_gate & velocity_note_allowed),
        .key_on(velocity_key_on & velocity_note_allowed),
        .key_notes(velocity_key_notes),
        .key_velocities(velocity_key_values),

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
    timbre_control #(.DEFAULT_TIMBRE(3'd0)) u_timbre_control (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .timbre_press(timbre_press), .timbre_sel(timbre_sel)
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
        .clk(sys_clk), .rst_n(audio_rst_n), .sample_ce(sample_ce),
        .note_gate(voice_gate), .note_trigger(voice_trigger),
        .freq_words(voice_freq_words_bent), .velocities(voice_velocities),
        .timbre_sel(timbre_sel_engine), .custom_brightness(expression_brightness),
        .voice_active(voice_active), .voice_busy(synth_voice_busy),
        .busy(synth_busy), .overrun(synth_overrun),
        .alignment_error(synth_alignment_error),
        .sample_out(mixed_sample), .sample_valid(mixed_valid),
        .voice_samples_debug(), .voice_valid_debug()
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

    test_mode_control #(.HOLD_CYCLES(75_000_000), .TEST_TIMBRE(3'd6)) u_test_mode (
        .clk(sys_clk), .rst_n(audio_rst_n),
        .timbre_held(timbre_held), .vibrato_held(vibrato_held),
        .timbre_sel_in(timbre_sel),
        .test_mode(test_mode), .timbre_sel_out(timbre_sel_engine),
        .fx_bypass(fx_bypass), .vibrato_disable(vibrato_disable)
    );

    audio_vibrato #(
        .SAMPLE_RATE(48000),
        .VIBRATO_RATE_MILLIHZ(6000), // 速度：6Hz
        .DEPTH_SAMPLES(24)          // 深度：默认约±22音分
    ) u_vibrato (
        .clk(sys_clk),
        .rst_n(audio_rst_n),
        .sample_in(mixed_sample),
        .sample_in_valid(mixed_valid),
        .vibrato_enable(vibrato_held && !vibrato_disable),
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
        .master_volume(master_volume)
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
    status_rgb u_rgb (.clk(sys_clk), .rst_n(rst_n), .grb(rgb_color), .pin(rgb_out));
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

