`timescale 1ns/1ps
// ============================================================================
// tb_hdmi_serializer.v -- does the 4-lane serializer actually carry the words?
//
// The TB runs against Gowin's behavioural primitive models
// (simlib/gw5a/prim_sim.v, with the unresolvable GSR.GSRO reference replaced
// by 1'b1 -- see run.ps1).  So the bit order, the DDR behaviour and the
// 5 x FCLK relationship are the vendor's, not ours.
//
// Method: sample all four single-ended lane outputs once per bit time, then
// decode 10-bit words back out of the bit stream.
//   1. the clock lane must decode as 1111100000 at exactly one sample phase
//      (all ten rotations of that word are distinct, so the phase is unique),
//   2. at that phase the three data lanes must reproduce the driven words,
//   3. the N outputs must be the complements of the P outputs.
//
// Lane 0 carries 37*i mod 1024, which is a permutation of 1024 values, so the
// decoded stream identifies its own alignment: there is no need to guess how
// many pixel periods the primitive delays.
// ============================================================================
module tb_hdmi_serializer;

    localparam integer NT = 300;          // pixel words driven
    localparam integer NS = NT*10 + 40;   // bit times sampled

    reg pclk    = 1'b0;                   // 25 MHz pixel clock
    reg pclk_5x = 1'b0;                   // 125 MHz serial clock, aligned edges
    reg rst_n   = 1'b0;
    reg [9:0] q0 = 10'd0, q1 = 10'd0, q2 = 10'd0;

    wire d0p, d0n, d1p, d1n, d2p, d2n, ckp, ckn;

    hdmi_serializer dut (
        .pclk(pclk), .pclk_5x(pclk_5x), .rst_n(rst_n),
        .q0(q0), .q1(q1), .q2(q2),
        .tmds_d0_p(d0p), .tmds_d0_n(d0n),
        .tmds_d1_p(d1p), .tmds_d1_n(d1n),
        .tmds_d2_p(d2p), .tmds_d2_n(d2n),
        .tmds_ck_p(ckp), .tmds_ck_n(ckn)
    );

    always #20 pclk    = ~pclk;
    always #4  pclk_5x = ~pclk_5x;

    reg [3:0] bits [0:NS-1];              // {ck, d2, d1, d0} at bit time k
    integer k, j, pp, ww, ok, hits;
    integer errors, trans, checked;
    integer phase, anchor_j, anchor_m, best_hits;

    function [9:0] drv0;
        input integer i;
        begin drv0 = (i * 37) % 1024; end
    endfunction

    function [9:0] drv1;
        input integer i;
        begin drv1 = (i * 91 + 5) % 1024; end
    endfunction

    function [9:0] drv2;
        input integer i;
        begin drv2 = ((i * 13) ^ (i << 3)) % 1024; end
    endfunction

    function [9:0] word_at;
        input integer l;      // lane 0..3
        input integer ph;     // sample phase 0..9
        input integer wi;     // which pixel word from the start of the window
        integer i;
        begin
            word_at = 10'd0;
            for (i = 0; i < 10; i = i + 1)
                word_at[i] = bits[ph + 10*wi + i][l];
        end
    endfunction

    initial begin
        $dumpfile("tb_hdmi_serializer.vcd");
        $dumpvars(0, tb_hdmi_serializer);

        // ---- sample every bit time -----------------------------------
        // Bit times are 4 ns wide, boundaries on multiples of 4, so sampling
        // at 2 mod 4 lands in the middle of each bit.
        #202;
        for (k = 0; k < NS; k = k + 1) begin
            bits[k] = {ckp, d2p, d1p, d0p};
            #4;
        end
    end

    initial begin
        // ---- drive the three data lanes ------------------------------
        repeat (5) @(negedge pclk);
        rst_n = 1'b1;
        for (j = 0; j < NT; j = j + 1) begin
            q0 = drv0(j);
            q1 = drv1(j);
            q2 = drv2(j);
            @(negedge pclk);
        end
    end

    initial begin
        errors = 0;

        // Both loops above have finished by now.
        #13000;

        // ---- 1. clock lane -------------------------------------------
        phase = -1;
        for (pp = 0; pp < 10; pp = pp + 1) begin
            ok = 1;
            for (ww = 3; ww < 12; ww = ww + 1)
                if (word_at(3, pp, ww) !== 10'b1111100000)
                    ok = 0;
            if (ok) begin
                if (phase >= 0) begin
                    errors = errors + 1;
                    $display("FAIL clock lane matches at several phases (%0d and %0d)",
                             phase, pp);
                end else
                    phase = pp;
            end
        end
        if (phase < 0) begin
            errors = errors + 1;
            $display("FAIL clock lane never decodes as 1111100000");
        end else
            $display("PASS clock lane is 1111100000 at sample phase %0d", phase);

        // ---- 2. align lane 0 against the driven sequence -------------
        anchor_j = -1;
        anchor_m = -1;
        best_hits = 0;
        if (phase >= 0) begin
            for (j = 0; j < 20 && best_hits < 12; j = j + 1) begin
                for (ww = 0; ww < NT; ww = ww + 1) begin
                    if (word_at(0, phase, j) == drv0(ww)) begin
                        ok = 1;
                        hits = 0;
                        for (k = 0; k < 12; k = k + 1)
                            if (j + k < NT && ww + k < NT) begin
                                if (word_at(0, phase, j + k) !== drv0(ww + k))
                                    ok = 0;
                                else
                                    hits = hits + 1;
                            end
                        if (ok && hits > best_hits) begin
                            best_hits = hits;
                            anchor_j  = j;
                            anchor_m  = ww;
                        end
                    end
                end
            end
        end

        if (best_hits < 12) begin
            errors = errors + 1;
            $display("FAIL lane 0 does not reproduce the driven sequence (best run %0d)",
                     best_hits);
        end else begin
            $display("PASS lane 0 aligned: driven word %0d appears as decoded word %0d (lag %0d pixel periods)",
                     anchor_m, anchor_j, anchor_j - anchor_m);
        end

        // ---- 3. compare everything that overlaps both windows --------
        checked = 0;
        if (anchor_j >= 0) begin
            for (k = 0; k < NT; k = k + 1) begin
                j = anchor_j + k;
                ww = anchor_m + k;
                if (j < NT && ww < NT) begin
                    checked = checked + 1;
                    if (word_at(0, phase, j) !== drv0(ww) ||
                        word_at(1, phase, j) !== drv1(ww) ||
                        word_at(2, phase, j) !== drv2(ww)) begin
                        errors = errors + 1;
                        if (errors < 8)
                            $display("FAIL word %0d: decoded %b %b %b, driven %b %b %b",
                                     ww,
                                     word_at(0, phase, j), word_at(1, phase, j),
                                     word_at(2, phase, j),
                                     drv0(ww), drv1(ww), drv2(ww));
                    end
                end
            end
        end
        if (checked < NT/2) begin
            errors = errors + 1;
            $display("FAIL only %0d words could be compared", checked);
        end else if (errors == 0)
            $display("PASS all %0d overlapping decoded words match on 3 lanes", checked);

        // ---- 4. differential pairs are complementary -----------------
        #1;
        if (d0n !== ~d0p || d1n !== ~d1p || d2n !== ~d2p || ckn !== ~ckp) begin
            errors = errors + 1;
            $display("FAIL a differential pair is not complementary");
        end else
            $display("PASS all four differential pairs are complementary");

        // ---- 5. information ------------------------------------------
        trans = 0;
        for (k = 1; k < NS; k = k + 1)
            if (bits[k][0] !== bits[k-1][0])
                trans = trans + 1;
        $display("INFO lane 0: %0d transitions over %0d bit times", trans, NS);

        if (errors == 0)
            $display("ALL HDMI_SERIALIZER TESTS PASSED");
        else
            $fatal(1, "HDMI_SERIALIZER FAILED");

        $finish;
    end

endmodule
