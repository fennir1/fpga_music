`timescale 1ns/1ps
// ============================================================================
// audio_delay_v2.v -- stereo ping-pong delay with damped cross feedback.
//
// Topology
// --------
//   mono = (dry_l + dry_r) / 2
//   left_line_in  = mono * IN_GAIN + FB * lowpass(right_line_out)
//   right_line_in = left_line_out
//
// The input therefore appears first on the left, then on the right one delay
// later, then the cross feedback sends it back to the left.  That is the
// classic ping-pong pattern, and a mono keyboard source still produces a
// wide stereo effect.
//
// The feedback path has a one-pole low-pass (DAMPING_Q8) so successive
// repeats lose high frequencies instead of sounding like a hard copy.  The
// feedback sum is saturated to 16 bits, which also acts as a safe limiter if
// the player feeds a full-scale signal.
//
// Timing
// ------
// delay_line_li has a two-clock read pipeline.  proc_pipe marks the clock at
// which its output and the wet taps are valid.  The damping filter, the gain
// multiplies and the feedback sum are then registered over three more clocks,
// so the feedback path is split into short arithmetic steps.  The new line
// inputs are written on the next sample_en, which is about 1041 clocks later
// at 48 kHz; the extra pipeline registers therefore add no audio latency.
// ============================================================================
module audio_delay_v2 #(
    parameter integer DATA_W            = 16,
    parameter integer MAX_DELAY_SAMPLES = 16384,
    parameter integer ADDR_W            = 14,
    parameter integer FRAC_W            = 4,
    parameter integer DELAY_SAMPLES     = 14400,  // 300 ms at 48 kHz
    parameter integer IN_GAIN_Q8        = 200,    // 0.781
    parameter integer FEEDBACK_Q8       = 140,    // 0.547
    parameter integer DAMPING_Q8        = 160,    // one-pole coefficient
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
    // Mono input and registered copy used by the feedback calculation
    // ------------------------------------------------------------------
    wire signed [16:0] mono_sum =
        {audio_in_l[DATA_W-1], audio_in_l} +
        {audio_in_r[DATA_W-1], audio_in_r};
    wire signed [DATA_W-1:0] mono_in = mono_sum[16:1];

    reg signed [DATA_W-1:0] x_hold;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            x_hold <= {DATA_W{1'b0}};
        else if (sample_en_i)
            x_hold <= mono_in;
    end

    // ------------------------------------------------------------------
    // Two delay lines
    // ------------------------------------------------------------------
    localparam [ADDR_W+FRAC_W-1:0] DELAY_FIXED = DELAY_SAMPLES << FRAC_W;

    reg  signed [DATA_W-1:0] l_in_reg;
    reg  signed [DATA_W-1:0] r_in_reg;
    wire signed [DATA_W-1:0] l_out;
    wire signed [DATA_W-1:0] r_out;

    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_delay_l (
        .clk(clk), .rst_n(rst_n), .data_in(l_in_reg), .data_out(l_out),
        .delay_samples(DELAY_FIXED), .sample_en(sample_en_i)
    );

    delay_line_li #(
        .DATA_W(DATA_W), .MAX_DELAY_SAMPLES(MAX_DELAY_SAMPLES),
        .ADDR_W(ADDR_W), .FRAC_W(FRAC_W)
    ) u_delay_r (
        .clk(clk), .rst_n(rst_n), .data_in(r_in_reg), .data_out(r_out),
        .delay_samples(DELAY_FIXED), .sample_en(sample_en_i)
    );

    // ------------------------------------------------------------------
    // Feedback processing pipeline
    //
    // The damping filter, the two gain multiplies and the feedback sum are
    // split over three clocks.  A sample lasts about 1041 clocks at 48 kHz,
    // so this costs nothing in audio terms and keeps every arithmetic step
    // inside one 20 ns clock at 50 MHz.
    // ------------------------------------------------------------------
    reg [4:0] proc_pipe;
    wire      s1_en      = proc_pipe[2];
    wire      s2_en      = proc_pipe[3];
    wire      s3_en      = proc_pipe[4];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            proc_pipe <= 5'd0;
        else
            proc_pipe <= {proc_pipe[3:0], sample_en_i};
    end

    reg signed [39:0] lp_acc;
    reg signed [39:0] damp_x;
    reg signed [39:0] damp_diff;
    reg signed [39:0] damp_product;
    reg signed [39:0] damp_next;
    reg signed [15:0] damp_s;
    reg signed [15:0] l_out_s;
    reg signed [15:0] r_out_s;
    reg signed [31:0] fb_r;
    reg signed [31:0] in_r;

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
            lp_acc      <= 40'sd0;
            damp_x      <= 40'sd0;
            damp_diff   <= 40'sd0;
            damp_product<= 40'sd0;
            damp_next   <= 40'sd0;
            damp_s      <= 16'sd0;
            l_out_s     <= 16'sd0;
            r_out_s     <= 16'sd0;
            fb_r        <= 32'sd0;
            in_r        <= 32'sd0;
            l_in_reg    <= 16'sd0;
            r_in_reg    <= 16'sd0;
            audio_out_l <= 16'sd0;
            audio_out_r <= 16'sd0;
            out_valid   <= 1'b0;
        end else begin
            out_valid <= s3_en;

            if (s1_en) begin
                // One-pole low-pass on the right line output.  lp_acc is
                // scaled by 256 to keep the filter state in Q8.
                damp_x       = $signed(r_out) <<< 8;
                damp_diff    = damp_x - lp_acc;
                damp_product = damp_diff * $signed(DAMPING_Q8);
                damp_next    = lp_acc + (damp_product >>> 8);
                lp_acc       <= damp_next;

                // damp_next is Q8-scaled; bits [23:8] are the 16-bit sample.
                damp_s       <= damp_next[23:8];
                l_out_s      <= l_out;
                r_out_s      <= r_out;
            end

            if (s2_en) begin
                fb_r <= ($signed(damp_s) * $signed(FEEDBACK_Q8)) >>> 8;
                in_r <= ($signed(x_hold) * $signed(IN_GAIN_Q8)) >>> 8;
            end

            if (s3_en) begin
                l_in_reg <= sat_data(in_r + fb_r);
                r_in_reg <= l_out_s;

                audio_out_l <= sat_data(
                    ($signed(l_out_s) * $signed(WET_MAKEUP_Q8)) >>> 8);
                audio_out_r <= sat_data(
                    ($signed(r_out_s) * $signed(WET_MAKEUP_Q8)) >>> 8);
            end
        end
    end

endmodule

