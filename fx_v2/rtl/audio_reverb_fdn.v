`timescale 1ns/1ps
// ============================================================================
// audio_reverb_fdn.v -- 8-line feedback delay network reverb.
//
// Signal flow
// -----------
//   stereo in -> predelay -> 2 allpass diffusers per channel -> FDN
//   FDN: 8 delay lines, one-pole damping, 8x8 Hadamard feedback, LFO
//   modulation -> stereo taps -> DC blocker -> stereo out
//
// The Hadamard matrix is implemented as a three-stage fast Walsh-Hadamard
// butterfly (24 add/sub, no multipliers).  Its 1/sqrt(8) normalisation is
// folded into the per-line feedback coefficients, so the loop gain is the
// coefficient itself and remains below one.
//
// Stereo: left predelay feeds FDN lines 0/2/4/6 and right feeds 1/3/5/7,
// with alternating signs.  The wet output is taken as even-line and
// odd-line sums, then widened with a mid/side control.
//
// The module runs entirely on sample_en strobes.  Each sample is processed
// over several 50 MHz clocks, which leaves plenty of timing margin at
// 48 kHz (about 1041 clocks per sample).
// ============================================================================
module audio_reverb_fdn #(
    parameter integer DATA_W            = 16,
    parameter integer MAX_DELAY_SAMPLES = 4096,
    parameter integer ADDR_W            = 12,
    parameter integer FRAC_W            = 4,
    parameter integer PREDELAY_SAMPLES  = 480,
    parameter integer DAMPING_Q8        = 96,
    parameter integer STEREO_WIDTH_Q8   = 128,
    parameter integer WET_MAKEUP_Q8     = 1024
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

    // ------------------------------------------------------------------
    // Internal reset: hold the delay-line clear walk for 32768 clocks
    // after power-up / external reset.  This guarantees zeroed BRAM even
    // if the external reset button is only tapped briefly.
    // ------------------------------------------------------------------
    reg [15:0] init_cnt;
    reg        int_rst_n_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            init_cnt    <= 16'd0;
            int_rst_n_r <= 1'b0;
        end else begin
            if (!init_cnt[15])
                init_cnt <= init_cnt + 1'b1;
            if (init_cnt[15])
                int_rst_n_r <= 1'b1;
        end
    end

    assign ready       = int_rst_n_r;
    wire   sample_en_i = sample_en && int_rst_n_r;
    wire   rst_i       = int_rst_n_r;

    // ------------------------------------------------------------------
    // Delay-line tuning
    // ------------------------------------------------------------------
    localparam integer D0 = 997;
    localparam integer D1 = 1097;
    localparam integer D2 = 1213;
    localparam integer D3 = 1289;
    localparam integer D4 = 1381;
    localparam integer D5 = 1453;
    localparam integer D6 = 1531;
    localparam integer D7 = 1597;

    // Per-line feedback, Q15.  These are g/sqrt(8), with g around 0.84
    // to 0.94.  The spread makes the tail less periodic.
    localparam [15:0] FB0 = 16'd9800;
    localparam [15:0] FB1 = 16'd10100;
    localparam [15:0] FB2 = 16'd10350;
    localparam [15:0] FB3 = 16'd10600;
    localparam [15:0] FB4 = 16'd9800;
    localparam [15:0] FB5 = 16'd10100;
    localparam [15:0] FB6 = 16'd10350;
    localparam [15:0] FB7 = 16'd10600;

    localparam integer LFO_INC = 300;   // 300 * 48000 / 2^24 = 0.858 Hz
    localparam signed [16:0] MOD_DEPTH = 17'sd15;

    // ------------------------------------------------------------------
    // LFO: 24-bit phase, bipolar triangle, per-line phase offsets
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

    wire signed [16:0] lfo0, lfo1, lfo2, lfo3;
    wire signed [16:0] lfo4, lfo5, lfo6, lfo7;
    wire signed [31:0] mod0, mod1, mod2, mod3;
    wire signed [31:0] mod4, mod5, mod6, mod7;

    assign lfo0 = lfo_tri(lfo_phase + 24'h000000);
    assign lfo1 = lfo_tri(lfo_phase + 24'h200000);
    assign lfo2 = lfo_tri(lfo_phase + 24'h400000);
    assign lfo3 = lfo_tri(lfo_phase + 24'h600000);
    assign lfo4 = lfo_tri(lfo_phase + 24'h800000);
    assign lfo5 = lfo_tri(lfo_phase + 24'hA00000);
    assign lfo6 = lfo_tri(lfo_phase + 24'hC00000);
    assign lfo7 = lfo_tri(lfo_phase + 24'hE00000);

    assign mod0 = (lfo0 * MOD_DEPTH) >>> 14;
    assign mod1 = (lfo1 * MOD_DEPTH) >>> 14;
    assign mod2 = (lfo2 * MOD_DEPTH) >>> 14;
    assign mod3 = (lfo3 * MOD_DEPTH) >>> 14;
    assign mod4 = (lfo4 * MOD_DEPTH) >>> 14;
    assign mod5 = (lfo5 * MOD_DEPTH) >>> 14;
    assign mod6 = (lfo6 * MOD_DEPTH) >>> 14;
    assign mod7 = (lfo7 * MOD_DEPTH) >>> 14;

    wire [ADDR_W+FRAC_W-1:0] dly0, dly1, dly2, dly3;
    wire [ADDR_W+FRAC_W-1:0] dly4, dly5, dly6, dly7;

    assign dly0 = (D0 + mod0) << FRAC_W;
    assign dly1 = (D1 + mod1) << FRAC_W;
    assign dly2 = (D2 + mod2) << FRAC_W;
    assign dly3 = (D3 + mod3) << FRAC_W;
    assign dly4 = (D4 + mod4) << FRAC_W;
    assign dly5 = (D5 + mod5) << FRAC_W;
    assign dly6 = (D6 + mod6) << FRAC_W;
    assign dly7 = (D7 + mod7) << FRAC_W;

    // ------------------------------------------------------------------
    // Predelay and input diffusion
    // ------------------------------------------------------------------
    wire [ADDR_W+FRAC_W-1:0] pd_delay = PREDELAY_SAMPLES << FRAC_W;

    wire signed [DATA_W-1:0] pd_l;
    wire signed [DATA_W-1:0] pd_r;
    wire signed [DATA_W-1:0] ap1_l;
    wire signed [DATA_W-1:0] ap2_l;
    wire signed [DATA_W-1:0] ap1_r;
    wire signed [DATA_W-1:0] ap2_r;

    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_predelay_l (
        .clk(clk), .rst_n(rst_i), .data_in(audio_in_l), .data_out(pd_l),
        .delay_samples(pd_delay), .sample_en(sample_en_i)
    );

    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_predelay_r (
        .clk(clk), .rst_n(rst_i), .data_in(audio_in_r), .data_out(pd_r),
        .delay_samples(pd_delay), .sample_en(sample_en_i)
    );

    // L: 142 then 107 samples; R: 379 then 277 samples.  Different lengths
    // decorrelate the two channels so the onset is wide rather than mono.
    allpass_diff #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(512), .ADDR_W(9),
        .FRAC_W(FRAC_W), .DELAY_SAMPLES(142), .G_Q8(128)
    ) u_ap1_l (
        .clk(clk), .rst_n(rst_i), .sample_en(sample_en_i),
        .data_in(pd_l), .data_out(ap1_l)
    );

    allpass_diff #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(512), .ADDR_W(9),
        .FRAC_W(FRAC_W), .DELAY_SAMPLES(107), .G_Q8(128)
    ) u_ap2_l (
        .clk(clk), .rst_n(rst_i), .sample_en(sample_en_i),
        .data_in(ap1_l), .data_out(ap2_l)
    );

    allpass_diff #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(512), .ADDR_W(9),
        .FRAC_W(FRAC_W), .DELAY_SAMPLES(379), .G_Q8(128)
    ) u_ap1_r (
        .clk(clk), .rst_n(rst_i), .sample_en(sample_en_i),
        .data_in(pd_r), .data_out(ap1_r)
    );

    allpass_diff #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(512), .ADDR_W(9),
        .FRAC_W(FRAC_W), .DELAY_SAMPLES(277), .G_Q8(128)
    ) u_ap2_r (
        .clk(clk), .rst_n(rst_i), .sample_en(sample_en_i),
        .data_in(ap1_r), .data_out(ap2_r)
    );

    reg signed [DATA_W-1:0] diff_l_s;
    reg signed [DATA_W-1:0] diff_r_s;
    wire signed [DATA_W-1:0] fdn_out [0:7];
    reg signed [DATA_W-1:0] inj_reg [0:7];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            diff_l_s <= {DATA_W{1'b0}};
            diff_r_s <= {DATA_W{1'b0}};
        end else if (sample_en_i) begin
            diff_l_s <= ap2_l;
            diff_r_s <= ap2_r;
        end
    end

    // ------------------------------------------------------------------
    // Eight FDN delay lines
    // ------------------------------------------------------------------
    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_fdn0 (
        .clk(clk), .rst_n(rst_i), .data_in(inj_reg[0]), .data_out(fdn_out[0]),
        .delay_samples(dly0), .sample_en(sample_en_i)
    );
    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_fdn1 (
        .clk(clk), .rst_n(rst_i), .data_in(inj_reg[1]), .data_out(fdn_out[1]),
        .delay_samples(dly1), .sample_en(sample_en_i)
    );
    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_fdn2 (
        .clk(clk), .rst_n(rst_i), .data_in(inj_reg[2]), .data_out(fdn_out[2]),
        .delay_samples(dly2), .sample_en(sample_en_i)
    );
    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_fdn3 (
        .clk(clk), .rst_n(rst_i), .data_in(inj_reg[3]), .data_out(fdn_out[3]),
        .delay_samples(dly3), .sample_en(sample_en_i)
    );
    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_fdn4 (
        .clk(clk), .rst_n(rst_i), .data_in(inj_reg[4]), .data_out(fdn_out[4]),
        .delay_samples(dly4), .sample_en(sample_en_i)
    );
    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_fdn5 (
        .clk(clk), .rst_n(rst_i), .data_in(inj_reg[5]), .data_out(fdn_out[5]),
        .delay_samples(dly5), .sample_en(sample_en_i)
    );
    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_fdn6 (
        .clk(clk), .rst_n(rst_i), .data_in(inj_reg[6]), .data_out(fdn_out[6]),
        .delay_samples(dly6), .sample_en(sample_en_i)
    );
    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_fdn7 (
        .clk(clk), .rst_n(rst_i), .data_in(inj_reg[7]), .data_out(fdn_out[7]),
        .delay_samples(dly7), .sample_en(sample_en_i)
    );

    // ------------------------------------------------------------------
    // Feedback processing pipeline strobes.
    //
    // Stage 1 runs three clocks after sample_en, when the delay-line output
    // is valid.  The damping, Hadamard, coefficient multiply and injection
    // are then split over four clocks (s1..s4).  At 48 kHz a sample lasts
    // about 1041 clocks, so this adds no audio latency; it only gives the
    // 50 MHz timing an easy register boundary between every arithmetic step.
    // ------------------------------------------------------------------
    reg [6:0] proc_pipe;
    wire      s1_en      = proc_pipe[2];
    wire      s2_en      = proc_pipe[3];
    wire      s3_en      = proc_pipe[4];
    wire      s4_en      = proc_pipe[5];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            proc_pipe <= 7'd0;
        else
            proc_pipe <= {proc_pipe[5:0], sample_en_i};
    end

    // ------------------------------------------------------------------
    // Damping, Hadamard, feedback, injection, wet output
    // ------------------------------------------------------------------
    reg signed [31:0] lp_acc  [0:7];
    reg signed [15:0] lp_smp  [0:7];
    reg signed [31:0] h_val   [0:7];
    reg signed [31:0] fb_val  [0:7];

    reg signed [31:0] damp_x;
    reg signed [31:0] lp_calc;
    reg signed [31:0] a0, a1, a2, a3, a4, a5, a6, a7;
    reg signed [31:0] b0, b1, b2, b3, b4, b5, b6, b7;
    reg signed [31:0] sum_even, sum_odd;
    reg signed [31:0] mid, side;
    reg signed [31:0] wet_l, wet_r;
    reg signed [15:0] wet_l_s, wet_r_s;
    reg signed [31:0] dc_lp_l, dc_lp_r;
    integer           i;

    function signed [39:0] mul_fb;
        input signed [23:0] v;
        input signed [15:0] c;
        reg signed [39:0] p;
        begin
            // h is at most +/-262144 (19 bits), so the low 24 bits hold it.
            p = v * c;
            mul_fb = p;
        end
    endfunction

    function signed [15:0] sat16;
        input signed [31:0] v;
        begin
            if (v > 32'sd32767)
                sat16 = 16'sd32767;
            else if (v < -32'sd32768)
                sat16 = -16'sd32768;
            else
                sat16 = v[15:0];
        end
    endfunction

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 8; i = i + 1) begin
                lp_acc[i]  <= 32'sd0;
                lp_smp[i]  <= 16'sd0;
                h_val[i]   <= 32'sd0;
                fb_val[i]  <= 32'sd0;
                inj_reg[i] <= 16'sd0;
            end

            dc_lp_l  <= 32'sd0;
            dc_lp_r  <= 32'sd0;
            audio_out_l <= 16'sd0;
            audio_out_r <= 16'sd0;
            out_valid   <= 1'b0;
        end else begin
            out_valid <= s4_en;

            // ------------------------------------------------------------------
            // Stage 1: one-pole damping in Q8, registered into lp_acc/lp_smp
            // ------------------------------------------------------------------
            if (s1_en) begin
                for (i = 0; i < 8; i = i + 1) begin
                    damp_x  = $signed(fdn_out[i]) <<< 8;
                    lp_calc = lp_acc[i] +
                        (((damp_x - lp_acc[i]) * $signed(DAMPING_Q8)) >>> 8);
                    lp_acc[i] <= lp_calc;
                    lp_smp[i] <= lp_calc[23:8];
                end
            end

            // ------------------------------------------------------------------
            // Stage 2: three-stage fast Walsh-Hadamard transform (unnormalised)
            // ------------------------------------------------------------------
            if (s2_en) begin
                a0 = lp_smp[0] + lp_smp[1];
                a1 = lp_smp[0] - lp_smp[1];
                a2 = lp_smp[2] + lp_smp[3];
                a3 = lp_smp[2] - lp_smp[3];
                a4 = lp_smp[4] + lp_smp[5];
                a5 = lp_smp[4] - lp_smp[5];
                a6 = lp_smp[6] + lp_smp[7];
                a7 = lp_smp[6] - lp_smp[7];

                b0 = a0 + a2;
                b2 = a0 - a2;
                b1 = a1 + a3;
                b3 = a1 - a3;
                b4 = a4 + a6;
                b6 = a4 - a6;
                b5 = a5 + a7;
                b7 = a5 - a7;

                h_val[0] <= b0 + b4;
                h_val[4] <= b0 - b4;
                h_val[1] <= b1 + b5;
                h_val[5] <= b1 - b5;
                h_val[2] <= b2 + b6;
                h_val[6] <= b2 - b6;
                h_val[3] <= b3 + b7;
                h_val[7] <= b3 - b7;
            end

            // ------------------------------------------------------------------
            // Stage 3: multiply by feedback coefficients with the 1/sqrt(8)
            // normalisation already folded in.
            // ------------------------------------------------------------------
            if (s3_en) begin
                fb_val[0] <= mul_fb(h_val[0][23:0], FB0) >>> 15;
                fb_val[1] <= mul_fb(h_val[1][23:0], FB1) >>> 15;
                fb_val[2] <= mul_fb(h_val[2][23:0], FB2) >>> 15;
                fb_val[3] <= mul_fb(h_val[3][23:0], FB3) >>> 15;
                fb_val[4] <= mul_fb(h_val[4][23:0], FB4) >>> 15;
                fb_val[5] <= mul_fb(h_val[5][23:0], FB5) >>> 15;
                fb_val[6] <= mul_fb(h_val[6][23:0], FB6) >>> 15;
                fb_val[7] <= mul_fb(h_val[7][23:0], FB7) >>> 15;
            end

            // ------------------------------------------------------------------
            // Stage 4: alternating-sign stereo injection at half level, then
            // saturate and drive the delay lines.
            // ------------------------------------------------------------------
            if (s4_en) begin
                inj_reg[0] <= sat16(fb_val[0] + (diff_l_s >>> 1));
                inj_reg[1] <= sat16(fb_val[1] - (diff_r_s >>> 1));
                inj_reg[2] <= sat16(fb_val[2] - (diff_l_s >>> 1));
                inj_reg[3] <= sat16(fb_val[3] + (diff_r_s >>> 1));
                inj_reg[4] <= sat16(fb_val[4] + (diff_l_s >>> 1));
                inj_reg[5] <= sat16(fb_val[5] - (diff_r_s >>> 1));
                inj_reg[6] <= sat16(fb_val[6] - (diff_l_s >>> 1));
                inj_reg[7] <= sat16(fb_val[7] + (diff_r_s >>> 1));
            end

            // ------------------------------------------------------------------
            // Wet output pipeline.  The eight delay lines are BSRAM outputs;
            // summing them, widening to stereo, removing DC and applying the
            // makeup gain are split over four clocks so no BSRAM-to-register
            // path has to cross more than one arithmetic step.
            // ------------------------------------------------------------------
            if (s1_en) begin
                // Even lines are left-biased, odd lines right-biased.
                sum_even <= fdn_out[0] + fdn_out[2] + fdn_out[4] + fdn_out[6];
                sum_odd  <= fdn_out[1] + fdn_out[3] + fdn_out[5] + fdn_out[7];
            end

            if (s2_en) begin
                mid  <= (sum_even + sum_odd) >>> 3;
                side <= (sum_even - sum_odd) >>> 3;
            end

            if (s3_en) begin
                wet_l = mid + ((side * $signed(STEREO_WIDTH_Q8)) >>> 8);
                wet_r = mid - ((side * $signed(STEREO_WIDTH_Q8)) >>> 8);

                wet_l_s <= sat16(wet_l);
                wet_r_s <= sat16(wet_r);
            end

            if (s4_en) begin
                // ~7 Hz DC blocker, one-pole high-pass.
                dc_lp_l <= dc_lp_l +
                    ((($signed(wet_l_s) <<< 8) - dc_lp_l) >>> 10);
                dc_lp_r <= dc_lp_r +
                    ((($signed(wet_r_s) <<< 8) - dc_lp_r) >>> 10);

                audio_out_l <= sat16((($signed(wet_l_s) - (dc_lp_l >>> 8))
                                      * $signed(WET_MAKEUP_Q8)) >>> 8);
                audio_out_r <= sat16((($signed(wet_r_s) - (dc_lp_r >>> 8))
                                      * $signed(WET_MAKEUP_Q8)) >>> 8);
            end
        end
    end

endmodule
