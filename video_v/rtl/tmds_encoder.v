`timescale 1ns/1ps
// ============================================================================
// tmds_encoder.v -- DVI 1.0 / HDMI 8b10b TMDS encoder, one data channel.
//
//   de = 1 : d[7:0] is a pixel component, q[9:0] is the coded symbol.
//   de = 0 : c[1:0] is a control value, q[9:0] is a fixed control symbol and
//            the running disparity is reset to zero.
//
// The output is registered, so q is one clock behind (d, c, de).  The caller
// must keep that in mind: if the same de also feeds other logic that meets the
// encoder output, delay it by one clock as well.
//
// Stage 1 codes d[1:7] differentially on top of q_m[0] = d[0], so q_m[7:0]
// holds at most seven transitions either way; q_m[8] records which form was
// used (1 = XOR, 0 = XNOR) purely so the decoder can undo it.  Note that
// q_m[7:0] can still hold eight ones - for d = 0x01 the XOR form is 0xFF with
// zero transitions, which is the point: the criterion is transitions, not the
// number of ones.
//
// Stage 2 then inverts an odd-numbered symbol when the running disparity has
// to be pulled back, which keeps the AC-coupled link charge balanced (the
// board has 100 nF in series with every TMDS pair).  cnt must be the true
// accumulated (ones - zeros) of the symbols sent: it decides when to invert,
// so an approximation of it here lets the real disparity wander.
//
// Only three of q's bits carry information: q[9] tells whether the decoder has
// to invert q[7:0] back, q[8] tells XOR vs XNOR in stage 1, q[7:0] is the
// coded byte.  Control symbols are not decodable that way - the receiver maps
// them as whole 10-bit words.
// ============================================================================
module tmds_encoder (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] d,
    input  wire [1:0] c,
    input  wire       de,
    output reg  [9:0] q
);

    // ------------------------------------------------------------------
    // Stage 1: transition-reduced differential coding.
    // ------------------------------------------------------------------
    reg  [8:0] q_m;
    reg  [3:0] n1d;
    integer    i;

    always @(*) begin
        n1d = 4'd0;
        for (i = 0; i < 8; i = i + 1)
            n1d = n1d + {3'd0, d[i]};

        q_m[0] = d[0];
        if ((n1d > 4'd4) || ((n1d == 4'd4) && (d[0] == 1'b0))) begin
            // XNOR form: signal it with q_m[8] = 0.
            for (i = 1; i < 8; i = i + 1)
                q_m[i] = ~(q_m[i-1] ^ d[i]);
            q_m[8] = 1'b0;
        end else begin
            // XOR form: signal it with q_m[8] = 1.
            for (i = 1; i < 8; i = i + 1)
                q_m[i] = q_m[i-1] ^ d[i];
            q_m[8] = 1'b1;
        end
    end

    // ------------------------------------------------------------------
    // Stage 2: running-disparity correction.
    // ------------------------------------------------------------------
    reg [3:0] n1q, n0q;
    integer   j;

    always @(*) begin
        n1q = 4'd0;
        for (j = 0; j < 8; j = j + 1)
            n1q = n1q + {3'd0, q_m[j]};
        n0q = 4'd8 - n1q;
    end

    wire signed [5:0] s_n1q = {2'b00, n1q};
    wire signed [5:0] s_n0q = {2'b00, n0q};

    reg signed [5:0] cnt;

    wire inv = (cnt > 6'sd0 && n1q > n0q) ||
               (cnt < 6'sd0 && n0q > n1q);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            q   <= 10'd0;
            cnt <= 6'sd0;
        end else if (!de) begin
            // Blanking: control symbols, disparity starts over.
            cnt <= 6'sd0;
            case (c)
                2'b00:   q <= 10'b1101010100;
                2'b01:   q <= 10'b0010101011;
                2'b10:   q <= 10'b0101010100;
                default: q <= 10'b1010101011;
            endcase
        end else if (cnt == 6'sd0 || n1q == n0q) begin
            // Neutral start: pick the form that leaves the least disparity.
            q[9]   <= ~q_m[8];
            q[8]   <=  q_m[8];
            q[7:0] <=  q_m[8] ? q_m[7:0] : ~q_m[7:0];
            cnt    <=  q_m[8] ? (cnt + s_n1q - s_n0q)
                              : (cnt + s_n0q - s_n1q);
        end else if (inv) begin
            // q[9] adds a one; q_m[8] adds its own bit.  The +/-2 offset is
            // the pair (q[9], q_m[8]) read against a zero-disparity symbol.
            q[9]   <= 1'b1;
            q[8]   <= q_m[8];
            q[7:0] <= ~q_m[7:0];
            cnt    <= (q_m[8] ? (cnt + 6'sd2) : cnt) + s_n0q - s_n1q;
        end else begin
            q[9]   <= 1'b0;
            q[8]   <= q_m[8];
            q[7:0] <= q_m[7:0];
            cnt    <= (q_m[8] ? cnt : (cnt - 6'sd2)) + s_n1q - s_n0q;
        end
    end

endmodule
