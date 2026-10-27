`timescale 1ns/1ps
// ============================================================================
// audio_chorus_v2.v -- stereo quadrature chorus, two voices per channel.
//
// Four modulated delay taps are used:
//
//   left  voice 0:  0 degrees       left  voice 1: 180 degrees
//   right voice 0: 90 degrees       right voice 1: 270 degrees
//
// Both voices run from the same triangle LFO, so the two channels stay in
// quadrature rather than drifting apart.  The two voices within each channel
// use different base delays (about 11.7 ms and 18.3 ms), which gives a wider,
// less metallic image than one tap alone.  Each tap is linearly interpolated,
// so the modulation is smooth instead of stepping between integer samples.
//
// The module outputs wet sound only.  Dry/wet mixing and the effects slider
// live in audio_effects_v2.
// ============================================================================
module audio_chorus_v2 #(
    parameter integer DATA_W            = 16,
    parameter integer MAX_DELAY_SAMPLES = 2048,
    parameter integer ADDR_W            = 11,
    parameter integer FRAC_W            = 4,
    parameter integer BASE0_SAMPLES     = 560,   // 11.67 ms
    parameter integer BASE1_SAMPLES     = 880,   // 18.33 ms
    parameter integer DEPTH0_SAMPLES    = 96,    // +/- 2.0 ms
    parameter integer DEPTH1_SAMPLES    = 128,   // +/- 2.67 ms
    parameter integer LFO_INC           = 220,   // 0.629 Hz at 48 kHz
    parameter integer WET_MAKEUP_Q8     = 256
)(
    input  wire                         clk,
    input  wire                         rst_n,
    input  wire                         sample_en,
    input  wire signed [DATA_W-1:0]     audio_in_l,
    input  wire signed [DATA_W-1:0]     audio_in_r,
    output reg  signed [DATA_W-1:0]     audio_out_l,
    output reg  signed [DATA_W-1:0]     audio_out_r,
    output reg                          out_valid,
    output wire                         ready
);

    assign ready = rst_n;

    wire sample_en_i = sample_en && rst_n;

    // ------------------------------------------------------------------
    // Triangle LFO, four phase offsets
    // ------------------------------------------------------------------
    reg [23:0] lfo_phase;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            lfo_phase <= 24'd0;
        else if (sample_en_i)
            lfo_phase <= lfo_phase + LFO_INC;
    end

    function signed [16:0] lfo_tri;
        input [23:0] ph;
        reg signed [16:0] t;
        begin
            if (ph[23])
                t = 17'sd32767 - $signed({1'b0, ph[22:8]});
            else
                t = $signed({1'b0, ph[23:8]});

            lfo_tri = t - 17'sd16384;
        end
    endfunction

    wire signed [16:0] lfo0 = lfo_tri(lfo_phase + 24'h000000);
    wire signed [16:0] lfo1 = lfo_tri(lfo_phase + 24'h400000);
    wire signed [16:0] lfo2 = lfo_tri(lfo_phase + 24'h800000);
    wire signed [16:0] lfo3 = lfo_tri(lfo_phase + 24'hC00000);

    // lfo is Q14.  Converting the modulation to Q(FRAC_W) fixed point:
    //   samples * 2^FRAC_W = (lfo * depth) >> (14 - FRAC_W)
    localparam integer MOD_SHIFT = 14 - FRAC_W;

    wire signed [31:0] mod_l0 = ($signed(lfo0) * DEPTH0_SAMPLES) >>> MOD_SHIFT;
    wire signed [31:0] mod_l1 = ($signed(lfo2) * DEPTH1_SAMPLES) >>> MOD_SHIFT;
    wire signed [31:0] mod_r0 = ($signed(lfo1) * DEPTH0_SAMPLES) >>> MOD_SHIFT;
    wire signed [31:0] mod_r1 = ($signed(lfo3) * DEPTH1_SAMPLES) >>> MOD_SHIFT;

    wire [ADDR_W+FRAC_W-1:0] dly_l0 = (BASE0_SAMPLES << FRAC_W) + mod_l0;
    wire [ADDR_W+FRAC_W-1:0] dly_l1 = (BASE1_SAMPLES << FRAC_W) + mod_l1;
    wire [ADDR_W+FRAC_W-1:0] dly_r0 = (BASE0_SAMPLES << FRAC_W) + mod_r0;
    wire [ADDR_W+FRAC_W-1:0] dly_r1 = (BASE1_SAMPLES << FRAC_W) + mod_r1;

    // ------------------------------------------------------------------
    // Four tapped delay lines
    // ------------------------------------------------------------------
    wire signed [DATA_W-1:0] tap_l0, tap_l1, tap_r0, tap_r1;

    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_tap_l0 (
        .clk(clk), .rst_n(rst_n), .data_in(audio_in_l), .data_out(tap_l0),
        .delay_samples(dly_l0), .sample_en(sample_en_i)
    );

    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_tap_l1 (
        .clk(clk), .rst_n(rst_n), .data_in(audio_in_l), .data_out(tap_l1),
        .delay_samples(dly_l1), .sample_en(sample_en_i)
    );

    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_tap_r0 (
        .clk(clk), .rst_n(rst_n), .data_in(audio_in_r), .data_out(tap_r0),
        .delay_samples(dly_r0), .sample_en(sample_en_i)
    );

    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_tap_r1 (
        .clk(clk), .rst_n(rst_n), .data_in(audio_in_r), .data_out(tap_r1),
        .delay_samples(dly_r1), .sample_en(sample_en_i)
    );

    // ------------------------------------------------------------------
    // Read pipeline and two-voice average
    // ------------------------------------------------------------------
    reg [2:0] proc_pipe;
    wire      proc_valid = proc_pipe[2];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            proc_pipe <= 3'd0;
        else
            proc_pipe <= {proc_pipe[1:0], sample_en_i};
    end

    reg signed [31:0] sum_l;
    reg signed [31:0] sum_r;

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
            sum_l       <= 32'sd0;
            sum_r       <= 32'sd0;
            audio_out_l <= 16'sd0;
            audio_out_r <= 16'sd0;
            out_valid   <= 1'b0;
        end else begin
            out_valid <= proc_valid;

            if (proc_valid) begin
                sum_l = $signed(tap_l0) + $signed(tap_l1);
                sum_r = $signed(tap_r0) + $signed(tap_r1);

                // The sum has a factor of two, so >>1 restores unity gain.
                audio_out_l <= sat_data(
                    (sum_l * $signed(WET_MAKEUP_Q8)) >>> 9);
                audio_out_r <= sat_data(
                    (sum_r * $signed(WET_MAKEUP_Q8)) >>> 9);
            end
        end
    end

endmodule
