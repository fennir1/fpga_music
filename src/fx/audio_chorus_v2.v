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
    parameter integer MAX_DELAY_SAMPLES = 1024,
    parameter integer ADDR_W            = 10,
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

    function signed [14:0] lfo_tri;
        input [23:0] ph;
        reg signed [15:0] t;
        reg signed [15:0] bipolar;
        begin
            if (ph[23])
                t = 16'sd32767 - $signed({1'b0, ph[22:8]});
            else
                t = $signed({1'b0, ph[23:8]});

            bipolar = t - 16'sd16384;
            lfo_tri = bipolar[14:0]; // -16384..16383, redundant sign removed
        end
    endfunction

    wire signed [14:0] lfo0 = lfo_tri(lfo_phase + 24'h000000);
    wire signed [14:0] lfo1 = lfo_tri(lfo_phase + 24'h400000);
    wire signed [14:0] lfo2 = lfo_tri(lfo_phase + 24'h800000);
    wire signed [14:0] lfo3 = lfo_tri(lfo_phase + 24'hC00000);

    // lfo is Q14.  Converting the modulation to Q(FRAC_W) fixed point:
    //   samples * 2^FRAC_W = (lfo * depth) >> (14 - FRAC_W)
    localparam integer MOD_SHIFT = 14 - FRAC_W;

    // WIDTH_OPT_CHORUS: retain Q4 delay resolution and current modulation depth.
    localparam integer FIX_W=ADDR_W+FRAC_W;
    localparam integer MAX_DEPTH=DEPTH0_SAMPLES>DEPTH1_SAMPLES ? DEPTH0_SAMPLES : DEPTH1_SAMPLES;
    localparam integer DEPTH_W=MAX_DEPTH>0 ? $clog2(MAX_DEPTH+1)+1 : 2;
    localparam integer MOD_W=$clog2((MAX_DEPTH<<FRAC_W)+1)+1;
    localparam integer PRODUCT_W=15+DEPTH_W;
    localparam signed [DEPTH_W-1:0] DEPTH0_CODE=DEPTH0_SAMPLES, DEPTH1_CODE=DEPTH1_SAMPLES;
    localparam signed [FIX_W:0] BASE0_CODE=BASE0_SAMPLES<<FRAC_W;
    localparam signed [FIX_W:0] BASE1_CODE=BASE1_SAMPLES<<FRAC_W;
    wire signed [PRODUCT_W-1:0] mod_product_l0=lfo0*DEPTH0_CODE;
    wire signed [PRODUCT_W-1:0] mod_product_l1=lfo2*DEPTH1_CODE;
    wire signed [PRODUCT_W-1:0] mod_product_r0=lfo1*DEPTH0_CODE;
    wire signed [PRODUCT_W-1:0] mod_product_r1=lfo3*DEPTH1_CODE;
    wire signed [MOD_W-1:0] mod_l0=$signed(mod_product_l0[MOD_SHIFT+MOD_W-1:MOD_SHIFT]);
    wire signed [MOD_W-1:0] mod_l1=$signed(mod_product_l1[MOD_SHIFT+MOD_W-1:MOD_SHIFT]);
    wire signed [MOD_W-1:0] mod_r0=$signed(mod_product_r0[MOD_SHIFT+MOD_W-1:MOD_SHIFT]);
    wire signed [MOD_W-1:0] mod_r1=$signed(mod_product_r1[MOD_SHIFT+MOD_W-1:MOD_SHIFT]);
    wire signed [FIX_W:0] sum_delay_l0=BASE0_CODE+mod_l0;
    wire signed [FIX_W:0] sum_delay_l1=BASE1_CODE+mod_l1;
    wire signed [FIX_W:0] sum_delay_r0=BASE0_CODE+mod_r0;
    wire signed [FIX_W:0] sum_delay_r1=BASE1_CODE+mod_r1;
    // Parameter guards below prove these are nonnegative and fit FIX_W.
    wire [FIX_W-1:0] dly_l0=sum_delay_l0[FIX_W-1:0];
    wire [FIX_W-1:0] dly_l1=sum_delay_l1[FIX_W-1:0];
    wire [FIX_W-1:0] dly_r0=sum_delay_r0[FIX_W-1:0];
    wire [FIX_W-1:0] dly_r1=sum_delay_r1[FIX_W-1:0];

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

    // WIDTH_OPT_CHORUS_GAIN: 17-bit sum, narrow positive makeup coefficient.
    localparam integer GAIN_W=WET_MAKEUP_Q8>0 ? $clog2(WET_MAKEUP_Q8+1)+1 : 2;
    localparam integer OUT_PRODUCT_W=DATA_W+1+GAIN_W;
    localparam signed [GAIN_W-1:0] MAKEUP_CODE=WET_MAKEUP_Q8;
    wire signed [DATA_W:0] sum_l=$signed(tap_l0)+$signed(tap_l1);
    wire signed [DATA_W:0] sum_r=$signed(tap_r0)+$signed(tap_r1);
    wire signed [OUT_PRODUCT_W-1:0] product_l=sum_l*MAKEUP_CODE;
    wire signed [OUT_PRODUCT_W-1:0] product_r=sum_r*MAKEUP_CODE;
    localparam integer SAT_W=(OUT_PRODUCT_W-9)>17 ? OUT_PRODUCT_W-9 : 17;
    wire signed [OUT_PRODUCT_W-10:0] output_scaled_l=$signed(product_l[OUT_PRODUCT_W-1:9]);
    wire signed [OUT_PRODUCT_W-10:0] output_scaled_r=$signed(product_r[OUT_PRODUCT_W-1:9]);
    function signed [15:0] sat_data;
        input signed [SAT_W-1:0] v;
        begin
            if(v>32767) sat_data=16'sd32767;
            else if(v < -32768) sat_data=-16'sd32768;
            else sat_data=v[15:0];
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            audio_out_l <= 16'sd0;
            audio_out_r <= 16'sd0;
            out_valid   <= 1'b0;
        end else begin
            out_valid <= proc_valid;

            if (proc_valid) begin
                audio_out_l <= sat_data(output_scaled_l);
                audio_out_r <= sat_data(output_scaled_r);
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if(DATA_W!=16 || FRAC_W<1 || FRAC_W>14 || DEPTH0_SAMPLES<1 || DEPTH1_SAMPLES<1 ||
           WET_MAKEUP_Q8<0 || WET_MAKEUP_Q8>4096 ||
           BASE0_SAMPLES-DEPTH0_SAMPLES<1 || BASE1_SAMPLES-DEPTH1_SAMPLES<1 ||
           BASE0_SAMPLES+DEPTH0_SAMPLES>MAX_DELAY_SAMPLES-2 ||
           BASE1_SAMPLES+DEPTH1_SAMPLES>MAX_DELAY_SAMPLES-2)
            $fatal(1,"Chorus parameter range exceeds the configured delay buffer");
    end
`endif
endmodule

