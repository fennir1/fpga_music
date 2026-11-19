`timescale 1ns/1ps
// ============================================================================
// audio_effects_v2.v -- stereo effects wrapper with an independent wet slider.
//
// Signal flow
// -----------
//   stereo dry ----------------------------------------------> mix
//   stereo dry -> delay  (ping-pong)        -> wet latch ------> mix
//   stereo dry -> reverb (8-line FDN)       -> wet latch ------> mix
//   stereo dry -> chorus (quadrature)       -> wet latch ------> mix
//
// All three engines run continuously.  Mode changes therefore only select a
// different wet source; there is no engine start-up gap, and the delayed /
// reverberated history is already warm when a mode is selected.  The old wet
// path is faded out before effect_mode changes, so the switch is click-free.
//
// Control
// -------
//   next_event       debounced effect-type button (DELAY/REVERB/CHORUS)
//   bypass_toggle    debounced bypass button (dry <-> selected effect)
//   fx_wet_*         dedicated effects slider (already sampled/debounced)
//
// The wrapper contains no ADC, button synchroniser, DAC or gain control.
//
// Reset
// -----
// A local reset holds all delay-line clear walks for INIT_CLOCKS (32768)
// clocks after external reset.  This guarantees zeroed BRAM even if the reset
// button is tapped briefly.  The FDN adds its own internal clear hold, so
// fx_ready rises after both have completed.
//
// Output timing
// -------------
// Each engine declares its wet sample valid a few clocks after sample_en.  The
// wrapper latches that wet frame and mixes it on the next sample_en.  The dry
// path therefore has one sample of latency, which is inaudible and easy to
// account for in the top-level pipeline.
// ============================================================================
module audio_effects_v2 #(
    parameter integer DATA_W      = 16,
    parameter integer INIT_CLOCKS = 32768
)(
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         sample_en,
    input  wire signed [DATA_W-1:0]     audio_in_l,
    input  wire signed [DATA_W-1:0]     audio_in_r,
    input wire ext_set, force_bypass,
    input wire [1:0] ext_value,
    input wire bypass_set, bypass_val,
    output reg  signed [DATA_W-1:0]     audio_out_l,
    output reg  signed [DATA_W-1:0]     audio_out_r,
    output reg                          sample_valid,
    output wire                         fx_ready,
    output wire [1:0]                   effect_mode,
    output wire [1:0]                   selected_mode,
    output wire                         bypass_state,
    output wire [1:0]                   mode_src,
    output wire [1:0]                   bypass_src,

    // Effect-type button (debounced, one-clock press_event pulse)
    input  wire                         next_event,

    // Bypass button (debounced, one-clock press_event pulse)
    input  wire                         bypass_toggle,

    // Dedicated effects slider (0..127)
    input  wire [6:0]                   fx_wet_position,
    input  wire                         fx_wet_valid,
    input  wire                         fx_wet_strobe
);

    // ------------------------------------------------------------------
    // Local reset: hold delay-line clearing for INIT_CLOCKS
    // ------------------------------------------------------------------
    function integer clog2;
        input integer value;
        integer n;
        begin
            n = value - 1;
            clog2 = 0;
            while (n > 0) begin
                n = n >> 1;
                clog2 = clog2 + 1;
            end
            if (clog2 < 1)
                clog2 = 1;
        end
    endfunction

    localparam integer INIT_W = clog2(INIT_CLOCKS);

    reg [INIT_W-1:0] init_cnt;
    reg              fx_rst_n_r;
    wire             init_done = (init_cnt == INIT_CLOCKS - 1);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            init_cnt   <= {INIT_W{1'b0}};
            fx_rst_n_r <= 1'b0;
        end else begin
            if (!init_done)
                init_cnt <= init_cnt + 1'b1;
            if (init_done)
                fx_rst_n_r <= 1'b1;
        end
    end

    wire fx_rst_n    = fx_rst_n_r;
    wire sample_en_i = sample_en && fx_rst_n_r;

    // ------------------------------------------------------------------
    // Wet slider and mode control
    // ------------------------------------------------------------------
    wire [8:0] wet_gain_q8;
    wire       wet_settled;
    wire       wet_mute;

    fx_wet_control u_wet_control (
        .clk(clk),
        .rst_n(rst_n),
        .sample_ce(sample_en_i),
        .fx_wet_position(fx_wet_position),
        .fx_wet_valid(fx_wet_valid),
        .fx_wet_strobe(fx_wet_strobe),
        .mute(wet_mute),
        .wet_gain_q8(wet_gain_q8),
        .wet_valid(wet_settled)
    );

    wire [1:0] requested_mode;
    wire       mode_changed;
    wire       switching;

    effect_control_v2 u_mode_control (
        .clk(clk),
        .rst_n(rst_n),
        .next_event(next_event),
        .bypass_toggle(bypass_toggle),
        .sample_en(sample_en_i),
        .wet_gain_q8(wet_gain_q8),
        .effect_ready(fx_ready),
        .requested_mode(requested_mode),
        .effect_mode(effect_mode),
        .mode_changed(mode_changed),
        .wet_mute(wet_mute),
        .switching(switching),
        .ext_set(ext_set), .ext_value(ext_value), .force_bypass(force_bypass),
        .bypass_set(bypass_set), .bypass_val(bypass_val),
        .selected_mode_out(selected_mode), .bypass_state(bypass_state),
        .mode_src(mode_src), .bypass_src(bypass_src)

    );

    // ------------------------------------------------------------------
    // Delay engine
    // ------------------------------------------------------------------
    wire signed [DATA_W-1:0] delay_out_l;
    wire signed [DATA_W-1:0] delay_out_r;
    wire                     delay_valid;
    wire                     delay_ready;

    audio_delay_v2 #(
        .DATA_W(DATA_W)
    ) u_delay (
        .clk(clk),
        .rst_n(fx_rst_n),
        .sample_en(sample_en_i),
        .audio_in_l(audio_in_l),
        .audio_in_r(audio_in_r),
        .audio_out_l(delay_out_l),
        .audio_out_r(delay_out_r),
        .out_valid(delay_valid),
        .ready(delay_ready)
    );

    // ------------------------------------------------------------------
    // Reverb engine
    // ------------------------------------------------------------------
    wire signed [DATA_W-1:0] reverb_out_l;
    wire signed [DATA_W-1:0] reverb_out_r;
    wire                     reverb_valid;
    wire                     reverb_ready;

    audio_reverb_fdn #(
        .DATA_W(DATA_W)
    ) u_reverb (
        .clk(clk),
        .rst_n(fx_rst_n),
        .sample_en(sample_en_i),
        .audio_in_l(audio_in_l),
        .audio_in_r(audio_in_r),
        .audio_out_l(reverb_out_l),
        .audio_out_r(reverb_out_r),
        .out_valid(reverb_valid),
        .ready(reverb_ready)
    );

    // ------------------------------------------------------------------
    // Chorus engine
    // ------------------------------------------------------------------
    wire signed [DATA_W-1:0] chorus_out_l;
    wire signed [DATA_W-1:0] chorus_out_r;
    wire                     chorus_valid;
    wire                     chorus_ready;

    audio_chorus_v2 #(
        .DATA_W(DATA_W)
    ) u_chorus (
        .clk(clk),
        .rst_n(fx_rst_n),
        .sample_en(sample_en_i),
        .audio_in_l(audio_in_l),
        .audio_in_r(audio_in_r),
        .audio_out_l(chorus_out_l),
        .audio_out_r(chorus_out_r),
        .out_valid(chorus_valid),
        .ready(chorus_ready)
    );

    // The FDN is the last engine to finish its BRAM clear.  Delay and chorus
    // buffers are already cleared by the wrapper-level reset hold.
    assign fx_ready = fx_rst_n_r && reverb_ready;

    // ------------------------------------------------------------------
    // Wet frame latches, one per engine
    // ------------------------------------------------------------------
    reg signed [DATA_W-1:0] delay_wet_l;
    reg signed [DATA_W-1:0] delay_wet_r;
    reg signed [DATA_W-1:0] reverb_wet_l;
    reg signed [DATA_W-1:0] reverb_wet_r;
    reg signed [DATA_W-1:0] chorus_wet_l;
    reg signed [DATA_W-1:0] chorus_wet_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            delay_wet_l  <= {DATA_W{1'b0}};
            delay_wet_r  <= {DATA_W{1'b0}};
            reverb_wet_l <= {DATA_W{1'b0}};
            reverb_wet_r <= {DATA_W{1'b0}};
            chorus_wet_l <= {DATA_W{1'b0}};
            chorus_wet_r <= {DATA_W{1'b0}};
        end else begin
            if (delay_valid) begin
                delay_wet_l <= delay_out_l;
                delay_wet_r <= delay_out_r;
            end

            if (reverb_valid) begin
                reverb_wet_l <= reverb_out_l;
                reverb_wet_r <= reverb_out_r;
            end

            if (chorus_valid) begin
                chorus_wet_l <= chorus_out_l;
                chorus_wet_r <= chorus_out_r;
            end
        end
    end

    wire signed [DATA_W-1:0] selected_wet_l =
        (effect_mode == 2'd1) ? delay_wet_l  :
        (effect_mode == 2'd2) ? reverb_wet_l :
        (effect_mode == 2'd3) ? chorus_wet_l : {DATA_W{1'b0}};

    wire signed [DATA_W-1:0] selected_wet_r =
        (effect_mode == 2'd1) ? delay_wet_r  :
        (effect_mode == 2'd2) ? reverb_wet_r :
        (effect_mode == 2'd3) ? chorus_wet_r : {DATA_W{1'b0}};

    // ------------------------------------------------------------------
    // Dry/wet mixer
    // ------------------------------------------------------------------
    reg [8:0]         dry_gain;
    reg signed [31:0] mix_l;
    reg signed [31:0] mix_r;

    function signed [DATA_W-1:0] sat_data;
        input signed [31:0] v;
        begin
            if (v > 32'sd32767)
                sat_data = 16'sd32767;
            else if (v < -32'sd32768)
                sat_data = -16'sd32768;
            else
                sat_data = v[DATA_W-1:0];
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            audio_out_l  <= {DATA_W{1'b0}};
            audio_out_r  <= {DATA_W{1'b0}};
            sample_valid <= 1'b0;
            dry_gain     <= 9'd256;
            mix_l        <= 32'sd0;
            mix_r        <= 32'sd0;
        end else begin
            sample_valid <= sample_en;

            if (sample_en) begin
                if (wet_gain_q8 == 9'd0) begin
                    // Exact bypass; also keeps an uninitialised wet path
                    // from poisoning the dry signal after reset.
                    audio_out_l <= audio_in_l;
                    audio_out_r <= audio_in_r;
                end else if (wet_gain_q8 == 9'd256) begin
                    audio_out_l <= selected_wet_l;
                    audio_out_r <= selected_wet_r;
                end else begin
                    dry_gain = 9'd256 - wet_gain_q8;
                    mix_l = $signed(audio_in_l) * $signed({1'b0, dry_gain})
                          + $signed(selected_wet_l) * $signed({1'b0, wet_gain_q8});
                    mix_r = $signed(audio_in_r) * $signed({1'b0, dry_gain})
                          + $signed(selected_wet_r) * $signed({1'b0, wet_gain_q8});
                    audio_out_l <= sat_data(mix_l >>> 8);
                    audio_out_r <= sat_data(mix_r >>> 8);
                end
            end
        end
    end

endmodule


