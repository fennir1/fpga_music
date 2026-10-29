`timescale 1ns/1ps
// ============================================================================
// tb_tmds_encoder.v -- TMDS encoder regression.
//
// Checks
//   1. the four control symbols are exact,
//   2. blanking resets the running count (first active symbol after a blank
//      has q[9] == ~q[8], which is the cnt == 0 branch),
//   3. round trip: decode(q) == d for all 256 values, eight passes, with a
//      blanking gap between passes,
//   4. stage 1 is transition-minimal: q_m[7:0] holds exactly min(ones(d[7:1]),
//      7 - ones(d[7:1])) transitions (the DVI criterion is transitions, so a
//      q_m with eight ones is legal and happens for d = 0x01),
//   5. DC balance, measured as the true running ones - zeros of the emitted
//      symbols: |run| stays within 8 and a full 0..255 pass ends exactly at 0,
//   6. the same round trip over a pseudo-random stream with random blanking.
//
// The decoder below is the inverse of the DVI 1.0 encoder, not a copy of it:
//   q[9] = 1 -> q[7:0] was inverted,   q[9] = 0 -> it was sent as-is,
//   q[8] = 1 -> stage 1 used XOR,      q[8] = 0 -> stage 1 used XNOR.
// ============================================================================
module tb_tmds_encoder;

    reg        clk   = 1'b0;
    reg        rst_n = 1'b0;
    reg  [7:0] d     = 8'h00;
    reg  [1:0] c     = 2'b00;
    reg        de    = 1'b0;
    wire [9:0] q;

    always #5 clk = ~clk;

    tmds_encoder dut (
        .clk(clk), .rst_n(rst_n),
        .d(d), .c(c), .de(de), .q(q)
    );

    reg  [9:0] cap;
    integer    errors;
    integer    k, pass;
    integer    run, peak_run, max_trans, exp_trans;

    // ---------------------------------------------------------------- helpers
    function [9:0] ctrl_sym;
        input [1:0] cc;
        begin
            case (cc)
                2'b00:   ctrl_sym = 10'b1101010100;
                2'b01:   ctrl_sym = 10'b0010101011;
                2'b10:   ctrl_sym = 10'b0101010100;
                default: ctrl_sym = 10'b1010101011;
            endcase
        end
    endfunction

    function [7:0] tmd_decode;
        input [9:0] v;
        reg   [7:0] qm;
        integer    i;
        begin
            qm = v[9] ? ~v[7:0] : v[7:0];
            tmd_decode[0] = qm[0];
            for (i = 1; i < 8; i = i + 1)
                tmd_decode[i] = qm[i] ^ qm[i-1] ^ (v[8] ? 1'b0 : 1'b1);
        end
    endfunction

    function [7:0] qm_of;
        input [9:0] v;
        begin
            qm_of = v[9] ? ~v[7:0] : v[7:0];
        end
    endfunction

    function integer trans8;
        input [7:0] v;
        integer    i;
        begin
            trans8 = 0;
            for (i = 1; i < 8; i = i + 1)
                if (v[i] != v[i-1])
                    trans8 = trans8 + 1;
        end
    endfunction

    function integer pc7;
        input [7:0] v;
        integer    i;
        begin
            pc7 = 0;
            for (i = 1; i < 8; i = i + 1)
                pc7 = pc7 + v[i];
        end
    endfunction

    function integer ones10;
        input [9:0] v;
        integer    i;
        begin
            ones10 = 0;
            for (i = 0; i < 10; i = i + 1)
                ones10 = ones10 + v[i];
        end
    endfunction

    function integer transitions;
        input [9:0] v;
        integer    i;
        begin
            transitions = 0;
            for (i = 1; i < 10; i = i + 1)
                if (v[i] != v[i-1])
                    transitions = transitions + 1;
        end
    endfunction

    // Drive one symbol: inputs at the falling edge, sample q after the rising
    // edge that registers it.
    task send;
        input [7:0] dd;
        input [1:0] cc;
        input       dde;
        begin
            @(negedge clk);
            d  = dd;
            c  = cc;
            de = dde;
            @(posedge clk);
            #1;
            cap = q;
        end
    endtask

    // ------------------------------------------------------------------- main
    initial begin
        $dumpfile("tb_tmds_encoder.vcd");
        $dumpvars(0, tb_tmds_encoder);

        rst_n = 1'b0;
        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        errors = 0;

        // ---- 1. control symbols -------------------------------------
        for (k = 0; k < 4; k = k + 1) begin
            send(8'h00, k[1:0], 1'b0);
            if (cap !== ctrl_sym(k[1:0])) begin
                errors = errors + 1;
                $display("FAIL control c=%0d: q=%b expected %b",
                         k, cap, ctrl_sym(k[1:0]));
            end
        end
        if (errors == 0)
            $display("PASS control symbols");

        // ---- 2. blanking resets the running count -------------------
        send(8'hA5, 2'b00, 1'b0);
        send(8'h55, 2'b00, 1'b1);
        if (cap[9] !== ~cap[8]) begin
            errors = errors + 1;
            $display("FAIL disparity reset: q[9]=%0b q[8]=%0b", cap[9], cap[8]);
        end else
            $display("PASS disparity reset after blanking");

        // ---- 3./4./5. exhaustive round trip, stage 1, DC balance ----
        max_trans = 0;
        peak_run  = 0;

        // Start pass 0 from a known-zero running disparity.
        send(8'h00, 2'b00, 1'b0);

        for (pass = 0; pass < 8; pass = pass + 1) begin
            run = 0;

            for (k = 0; k < 256; k = k + 1) begin
                send(k[7:0], 2'b00, 1'b1);

                if (tmd_decode(cap) !== k[7:0]) begin
                    errors = errors + 1;
                    if (errors < 8)
                        $display("FAIL round trip d=%02h: q=%b decoded %02h",
                                 k[7:0], cap, tmd_decode(cap));
                end

                // Stage 1: the differential form is chosen to minimise
                // transitions, so q_m must carry exactly the smaller count.
                exp_trans = (pc7(k[7:0]) <= 7 - pc7(k[7:0]))
                            ? pc7(k[7:0]) : 7 - pc7(k[7:0]);
                if (trans8(qm_of(cap)) !== exp_trans) begin
                    errors = errors + 1;
                    if (errors < 8)
                        $display("FAIL stage 1 d=%02h: %0d transitions in q_m, minimum is %0d",
                                 k[7:0], trans8(qm_of(cap)), exp_trans);
                end

                run = run + 2 * ones10(cap) - 10;
                if (run > peak_run)  peak_run = run;
                if (-run > peak_run) peak_run = -run;

                if (transitions(cap) > max_trans)
                    max_trans = transitions(cap);
            end

            // Blanking resets the running disparity, so a whole 0..255 sweep
            // must come out exactly neutral.
            if (run != 0) begin
                errors = errors + 1;
                $display("FAIL DC balance after pass %0d: %0d", pass, run);
            end

            // Blanking between passes must reset the running disparity.  The
            // active symbol that proves the reset has already moved the count
            // by up to 8, so blank once more: the next pass must start from 0.
            send(8'h00, 2'b10, 1'b0);
            send(8'h00, 2'b00, 1'b1);
            if (cap[9] !== ~cap[8]) begin
                errors = errors + 1;
                $display("FAIL disparity reset in pass %0d", pass);
            end
            send(8'h00, 2'b00, 1'b0);
        end

        if (peak_run > 8) begin
            errors = errors + 1;
            $display("FAIL running disparity reached %0d, expected <= 8", peak_run);
        end

        if (errors == 0)
            $display("PASS round trip + stage 1 transition bound + DC balance (2048 symbols)");
        $display("INFO peak running disparity %0d, max transitions in one symbol %0d",
                 peak_run, max_trans);

        // ---- 6. pseudo-random stream with random blanking -----------
        // errors deliberately keeps accumulating: a failure in the exhaustive
        // phase must fail the run, not be washed away by a reset here.
        for (k = 0; k < 4000; k = k + 1) begin
            if (($random % 13) == 0) begin
                send(8'h00, $random, 1'b0);
                send(8'h00, 2'b00, 1'b1);
                if (cap[9] !== ~cap[8]) begin
                    errors = errors + 1;
                    if (errors < 8)
                        $display("FAIL random blanking reset");
                end
            end else begin
                d  = $random;
                send(d, 2'b00, 1'b1);
                if (tmd_decode(cap) !== d) begin
                    errors = errors + 1;
                    if (errors < 8)
                        $display("FAIL random round trip d=%02h: q=%b decoded %02h",
                                 d, cap, tmd_decode(cap));
                end
            end
        end

        if (errors == 0)
            $display("PASS random stream round trip (4000 symbols)");
        else
            $fatal(1, "TMDS ENCODER FAILED");

        $display("ALL TMDS_ENCODER TESTS PASSED");
        $finish;
    end

endmodule
