`timescale 1ns/1ps
// ============================================================================
// tb_hdmi_top.v -- read the picture back out of the serial pairs.
//
// The blocks were tested separately, so what this TB is really for is the
// wiring between them: which colour goes on which TMDS channel, whether the
// control words carry hsync/vsync the right way round, and whether the reset
// from the PLL leaves the whole chain coherent.
//
// Sampling follows the 5 x clock, like a receiver: one sample 2 ns after every
// FCLK edge, i.e. in the middle of each bit time.  That gives the bit stream in
// order with no sub-bit phase to guess; only the 10-bit word grouping is
// ambiguous, and the clock lane resolves it (its constant 1111100000 has ten
// distinct rotations, so exactly one grouping is right).
//
// Then, like a monitor:
//   1. find the first pixel of an active line (first non-control word after
//      control words),
//   2. decode all 640 pixels of that line and compare against the bar pattern,
//   3. decode the 160 blanking words that follow: all channels must carry the
//      same control word, vsync must stay inactive, and hsync must be low for
//      exactly 96 of them.
//
// A swapped red/blue or {hsync,vsync} order passes every per-block test and
// fails here.
// ============================================================================
module tb_hdmi_top;

    localparam integer NW    = 1700;           // pixel words inspected
    localparam integer NSAMP = NW*10 + 20;     // bit times sampled

    reg clk_in = 1'b0;
    always #10 clk_in = ~clk_in;               // 50 MHz

    wire d0p, d0n, d1p, d1n, d2p, d2n, ckp, ckn;

    hdmi_top dut (
        .clk_in(clk_in),
        .tmds_d0_p(d0p), .tmds_d0_n(d0n),
        .tmds_d1_p(d1p), .tmds_d1_n(d1n),
        .tmds_d2_p(d2p), .tmds_d2_n(d2n),
        .tmds_ck_p(ckp), .tmds_ck_n(ckn)
    );

    reg [3:0] bits [0:NSAMP-1];                // {ck, d2, d1, d0} per bit time
    reg       armed = 1'b0;
    integer   nb    = 0;

    // One sample in the middle of every bit: both FCLK edges start a bit.
    always @(dut.clk_pix5x) begin
        if (armed) begin
            #2;
            if (nb < NSAMP) begin
                bits[nb] = {ckp, d2p, d1p, d0p};
                nb = nb + 1;
            end
        end
    end

    integer errors, k, g, wi, x, i;
    integer group, x0, low_cnt, ctrl_px, checked;
    reg [9:0] w0, w1, w2;

    function [9:0] wd;
        input integer gg;                      // grouping offset 0..9
        input integer wwi;                     // which pixel word
        input integer l;                       // lane 0..3
        integer ii;
        begin
            wd = 10'd0;
            for (ii = 0; ii < 10; ii = ii + 1)
                wd[ii] = bits[gg + 10*wwi + ii][l];
        end
    endfunction

    function is_ctrl;
        input [9:0] v;
        begin
            is_ctrl = (v == 10'b1101010100) || (v == 10'b0010101011) ||
                      (v == 10'b0101010100) || (v == 10'b1010101011);
        end
    endfunction

    function [1:0] ctrl_val;
        input [9:0] v;
        begin
            case (v)
                10'b1101010100: ctrl_val = 2'b00;
                10'b0010101011: ctrl_val = 2'b01;
                10'b0101010100: ctrl_val = 2'b10;
                default:        ctrl_val = 2'b11;
            endcase
        end
    endfunction

    // Inverse of tmds_encoder: q[9] says the byte was inverted, q[8] says
    // stage 1 used XOR (1) or XNOR (0).
    function [7:0] tmds_dec;
        input [9:0] v;
        reg   [7:0] qm;
        integer    ii;
        begin
            qm = v[9] ? ~v[7:0] : v[7:0];
            tmds_dec[0] = qm[0];
            for (ii = 1; ii < 8; ii = ii + 1)
                tmds_dec[ii] = qm[ii] ^ qm[ii-1] ^ (v[8] ? 1'b0 : 1'b1);
        end
    endfunction

    // What video_pattern should be showing at x (640x480, 8 bars of 80).
    function [23:0] bar_rgb;
        input integer xx;
        integer       bi;
        begin
            bi = xx / 80;
            case (bi)
                0:       bar_rgb = 24'hFFFFFF;   // white
                1:       bar_rgb = 24'hFFFF00;   // yellow
                2:       bar_rgb = 24'h00FFFF;   // cyan
                3:       bar_rgb = 24'h00FF00;   // green
                4:       bar_rgb = 24'hFF00FF;   // magenta
                5:       bar_rgb = 24'hFF0000;   // red
                6:       bar_rgb = 24'h0000FF;   // blue
                default: bar_rgb = 24'h202020;   // dark grey
            endcase
        end
    endfunction

    initial begin
        $dumpfile("tb_hdmi_top.vcd");
        $dumpvars(0, tb_hdmi_top);

        @(posedge dut.locked);
        #200;
        armed = 1'b1;
        wait (nb >= NSAMP);
    end

    initial begin
        errors  = 0;
        checked = 0;

        wait (nb >= NSAMP);

        // ---- 1. word grouping from the clock lane --------------------
        group = -1;
        for (g = 0; g < 10; g = g + 1) begin
            k = 1;
            for (wi = 20; wi < 30 && k == 1; wi = wi + 1)
                if (wd(g, wi, 3) !== 10'b1111100000)
                    k = 0;
            if (k == 1) begin
                if (group >= 0) begin
                    errors = errors + 1;
                    $display("FAIL clock lane matches at groupings %0d and %0d", group, g);
                end else
                    group = g;
            end
        end

        if (group < 0) begin
            $display("FAIL clock lane never decodes as 1111100000");
            $fatal(1, "HDMI_TOP FAILED");
        end
        $display("PASS word grouping %0d, clock lane is 1111100000", group);

        // ---- 2. find the first active pixel of a line ----------------
        x0 = -1;
        for (wi = 6; wi < NW/2 && x0 < 0; wi = wi + 1) begin
            if (!is_ctrl(wd(group, wi, 0)) &&
                !is_ctrl(wd(group, wi, 1)) &&
                !is_ctrl(wd(group, wi, 2)) &&
                 is_ctrl(wd(group, wi-1, 0)) &&
                 is_ctrl(wd(group, wi-2, 0)) &&
                 is_ctrl(wd(group, wi-3, 0)) &&
                 is_ctrl(wd(group, wi-4, 0)))
                x0 = wi;
        end

        if (x0 < 0) begin
            $display("FAIL never found a control-to-active transition");
            $fatal(1, "HDMI_TOP FAILED");
        end
        if (x0 + 800 > NW) begin
            $display("FAIL window too small: line starts at word %0d of %0d", x0, NW);
            $fatal(1, "HDMI_TOP FAILED");
        end
        $display("INFO active line starts at word %0d", x0);

        // ---- 3. every pixel of the line ------------------------------
        // Channel 0 = blue, 1 = green, 2 = red.
        for (x = 0; x < 640; x = x + 1) begin
            w0 = wd(group, x0 + x, 0);
            w1 = wd(group, x0 + x, 1);
            w2 = wd(group, x0 + x, 2);
            checked = checked + 1;
            if ({tmds_dec(w2), tmds_dec(w1), tmds_dec(w0)} !== bar_rgb(x)) begin
                errors = errors + 1;
                if (errors < 8)
                    $display("FAIL x=%0d: decoded R G B = %02h %02h %02h, expected %06h",
                             x, tmds_dec(w2), tmds_dec(w1), tmds_dec(w0), bar_rgb(x));
            end
        end
        if (errors == 0)
            $display("PASS all 640 pixels of the line decode to the bar pattern");

        // ---- 4. the blanking words that follow -----------------------
        // 640x480: front porch 16, hsync 96, back porch 48.  During the
        // porch the control word is 00, during hsync it is 01 (sync asserted),
        // and vsync stays inactive across this whole line.
        low_cnt   = 0;   // pixels of hsync
        ctrl_px   = 0;   // blanking pixels that decoded cleanly
        for (x = 0; x < 160; x = x + 1) begin
            w0 = wd(group, x0 + 640 + x, 0);
            w1 = wd(group, x0 + 640 + x, 1);
            w2 = wd(group, x0 + 640 + x, 2);
            if (!is_ctrl(w0) || !is_ctrl(w1) || !is_ctrl(w2)) begin
                errors = errors + 1;
                if (errors < 8)
                    $display("FAIL blanking pixel %0d is not a control symbol", x);
            end else if (w0 !== w1 || w0 !== w2) begin
                errors = errors + 1;
                if (errors < 8)
                    $display("FAIL blanking pixel %0d: channels differ", x);
            end else begin
                // c[1] is vsync; a Verilog-2001 function result cannot be
                // bit-selected, so compare the whole value.
                if (ctrl_val(w0) >= 2'b10) begin
                    errors = errors + 1;
                    if (errors < 8)
                        $display("FAIL vsync asserted during line %0d blanking", x);
                end
                if (ctrl_val(w0) == 2'b01)
                    low_cnt = low_cnt + 1;
                if (x >= 16 && x < 112) begin
                    if (ctrl_val(w0) !== 2'b01) begin
                        errors = errors + 1;
                        if (errors < 8)
                            $display("FAIL blanking pixel %0d is not inside hsync", x);
                    end
                end else begin
                    if (ctrl_val(w0) !== 2'b00) begin
                        errors = errors + 1;
                        if (errors < 8)
                            $display("FAIL blanking pixel %0d is not idle", x);
                    end
                end
                ctrl_px = ctrl_px + 1;
            end
        end

        if (low_cnt != 96) begin
            errors = errors + 1;
            $display("FAIL hsync asserted for %0d blanking pixels, expected 96", low_cnt);
        end else
            $display("PASS blanking: 16 porch / 96 hsync / 48 back porch, vsync idle, channels agree");

        $display("INFO %0d pixels compared", checked);

        if (errors == 0)
            $display("ALL HDMI_TOP TESTS PASSED");
        else
            $fatal(1, "HDMI_TOP FAILED");

        $finish;
    end

endmodule
