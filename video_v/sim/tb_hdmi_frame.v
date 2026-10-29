`timescale 1ns/1ps
// ============================================================================
// tb_hdmi_frame.v -- one whole 800 x 525 frame, decoded off the four pairs.
//
// tb_hdmi_top checks one line.  This one plays a monitor: lock onto the word
// boundary, find the first active pixel, then decode 525 lines x 800 words
// straight off the differential pairs and check every one of the 420,000:
//
//   * 640 active pixels per line, R/G/B decoded back to 8 bits each and
//     compared with the bar pattern;
//   * the 160 blanking words of every line -- 16 front porch / 96 hsync / 48
//     back porch -- as control symbols, identical on all three channels, with
//     hsync asserted exactly on columns 656..751;
//   * each line is classified (active / blank / vsync) and the resulting
//     525-entry sequence is then required to be cyclically exactly
//     480 active, 10 blank, 2 vsync, 33 blank.  That one check pins down the
//     line length, the frame length and where vsync sits.
//
// The frame is anchored on the first active pixel instead of on vsync, so the
// test starts one line after reset rather than one frame later.  The cyclic
// check above is what makes that legitimate: any rotation of the frame is
// accepted, but only the correct frame has any rotation at all.
//
// Sampling is the same as tb_hdmi_top -- 2 ns after each FCLK edge, i.e. in
// the middle of every bit, with the word boundary resolved from the clock
// lane.  No VCD is written on purpose: this run decodes ~4.2 M samples and a
// waveform of it would be several hundred MB and of no use.
// ============================================================================
module tb_hdmi_frame;

    localparam integer H_ACTIVE = 640;
    localparam integer H_FRONT  = 16;
    localparam integer H_SYNC   = 96;
    localparam integer H_BACK   = 48;
    localparam integer H_TOTAL  = H_ACTIVE + H_FRONT + H_SYNC + H_BACK;  // 800
    localparam integer V_ACTIVE = 480;
    localparam integer V_FRONT  = 10;
    localparam integer V_SYNC   = 2;
    localparam integer V_BACK   = 33;
    localparam integer V_TOTAL  = V_ACTIVE + V_FRONT + V_SYNC + V_BACK;  // 525

    localparam integer HS_START = H_ACTIVE + H_FRONT;      // 656
    localparam integer HS_END   = HS_START + H_SYNC;       // 752
    localparam [9:0]   CLK_WORD = 10'b1111100000;

    localparam integer T_ACTIVE = 0;
    localparam integer T_BLANK  = 1;
    localparam integer T_VSYNC  = 2;

    reg clk_in = 1'b0;
    always #10 clk_in = ~clk_in;                           // 50 MHz

    wire d0p, d0n, d1p, d1n, d2p, d2n, ckp, ckn;

    hdmi_top dut (
        .clk_in(clk_in),
        .tmds_d0_p(d0p), .tmds_d0_n(d0n),
        .tmds_d1_p(d1p), .tmds_d1_n(d1n),
        .tmds_d2_p(d2p), .tmds_d2_n(d2n),
        .tmds_ck_p(ckp), .tmds_ck_n(ckn)
    );

    // ------------------------------------------------------------------
    // Sampler: one bit every FCLK edge, taken 2 ns later.
    // ------------------------------------------------------------------
    reg armed = 1'b0;
    reg done  = 1'b0;

    reg [9:0] srx, sr2, sr1, sr0;              // newest bit at [9], oldest [0]
    reg [9:0] cx [0:9], c2 [0:9], c1 [0:9], c0 [0:9];

    integer bit   = 0;                         // sample index mod 10
    integer nsamp = 0;
    integer phase = -1;                        // bit value at which a word ends

    always @(dut.clk_pix5x) begin
        if (armed && !done) begin
            #2;
            // New bit into [9], so when the register is full [0] is the
            // earliest sample -- the same convention as tb_hdmi_top's wd().
            srx = {ckp, srx[9:1]};
            sr2 = {d2p, sr2[9:1]};
            sr1 = {d1p, sr1[9:1]};
            sr0 = {d0p, sr0[9:1]};
            nsamp = nsamp + 1;

            if (phase < 0) begin
                // While the boundary is unknown, keep the word that ends at
                // every possible bit value; the clock lane picks the right one.
                cx[bit] = srx;
                c2[bit] = sr2;
                c1[bit] = sr1;
                c0[bit] = sr0;
                // Wait for the OSERs to settle: during the first few pixel
                // periods after reset the lanes are still starting up and the
                // clock lane can look like the right pattern at a phase that
                // is five bits off, so lock only after 300 samples and only
                // if the same phase has held for a hundred of them.
                if (nsamp >= 300) try_lock;
            end else if (bit == phase) begin
                take_word;
            end

            bit = bit + 1;
            if (bit == 10) bit = 0;
        end
    end

    integer last_hit = -1;
    integer hit_cnt  = 0;

    task try_lock;
        integer p, n, hit;
        begin
            n   = 0;
            hit = -1;
            for (p = 0; p < 10; p = p + 1)
                if (cx[p] === CLK_WORD) begin
                    n   = n + 1;
                    hit = p;
                end
            if (n == 1) begin
                if (hit == last_hit)
                    hit_cnt = hit_cnt + 1;
                else begin
                    last_hit = hit;
                    hit_cnt  = 1;
                end
                if (hit_cnt >= 100) begin
                    phase = hit;
                    $display("INFO word phase %0d locked after %0d bit samples", hit, nsamp);
                end
            end else begin
                last_hit = -1;
                hit_cnt  = 0;
            end
        end
    endtask

    // ------------------------------------------------------------------
    // Decoding helpers (identical to tb_hdmi_top)
    // ------------------------------------------------------------------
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

    function cv_hs;                            // c[0] = hsync
        input [9:0] v;
        begin
            cv_hs = ((ctrl_val(v) & 2'b01) != 2'b00);
        end
    endfunction

    function cv_vs;                            // c[1] = vsync
        input [9:0] v;
        begin
            cv_vs = ((ctrl_val(v) & 2'b10) != 2'b00);
        end
    endfunction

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

    // ------------------------------------------------------------------
    // Monitor state
    // ------------------------------------------------------------------
    reg [9:0] wd0, wd1, wd2;

    reg     anchored   = 1'b0;
    integer ctrl_run   = 0;
    integer words      = 0;

    integer L          = 0;         // line 0..524, counted from the anchor
    integer col        = 0;         // word 0..799 inside the line
    reg     cur_active = 1'b1;
    reg     line_vs    = 1'b0;

    integer ltype [0:524];
    integer n_act = 0, n_blank = 0, n_vs = 0;
    integer err = 0, px = 0;

    task fail;
        input integer              code;
        input [23:0]               got;
        input [23:0]               exp;
        begin
            err = err + 1;
            if (err <= 10) begin
                case (code)
                    0: $display("FAIL line %0d col %0d: control symbol inside active video", L, col);
                    1: $display("FAIL line %0d col %0d: pixel %06h, expected %06h", L, col, got, exp);
                    2: $display("FAIL line %0d col %0d: blanking word %03h is not a control symbol", L, col, got[9:0]);
                    3: $display("FAIL line %0d col %0d: control symbols differ between channels (%03h vs %03h)",
                                L, col, got[9:0], exp[9:0]);
                    4: $display("FAIL line %0d col %0d: hsync level is %0d, expected %0d",
                                L, col, got[0], exp[0]);
                    5: $display("FAIL line %0d col %0d: vsync asserted on a video line", L, col);
                    6: $display("FAIL line %0d col %0d: vsync dropped inside a line", L, col);
                endcase
            end
        end
    endtask

    // A word in the blanking region (or a whole non-active line).
    task ctrl_check;
        input allow_vs;
        input hs;
        begin
            if (!(is_ctrl(wd0) && is_ctrl(wd1) && is_ctrl(wd2)))
                fail(2, {14'd0, wd0}, 24'd0);
            else if (!(wd0 === wd1 && wd1 === wd2))
                fail(3, {14'd0, wd2}, {14'd0, wd0});
            else begin
                if (cv_hs(wd0) !== hs)
                    fail(4, {23'd0, hs}, {23'd0, cv_hs(wd0)});
                if (line_vs && !cv_vs(wd0))
                    fail(6, 24'd0, 24'd0);
                if (cv_vs(wd0)) begin
                    if (!allow_vs)
                        fail(5, 24'd0, 24'd0);
                    line_vs = 1'b1;
                end
            end
        end
    endtask

    task consume;
        reg [23:0] got, exp;
        reg        allc, hs;
        begin
            hs   = (col >= HS_START) && (col < HS_END);
            allc = is_ctrl(wd0) && is_ctrl(wd1) && is_ctrl(wd2);

            if (col == 0) begin
                // The first word of a line says whether this line carries video.
                cur_active = !allc;
                line_vs    = 1'b0;
            end

            if (cur_active) begin
                if (col < H_ACTIVE) begin
                    px = px + 1;
                    if (allc)
                        fail(0, 24'd0, 24'd0);
                    else begin
                        got = {tmds_dec(wd2), tmds_dec(wd1), tmds_dec(wd0)};
                        exp = bar_rgb(col);
                        if (got !== exp)
                            fail(1, got, exp);
                    end
                end else
                    ctrl_check(1'b0, hs);      // vsync must stay idle here
            end else
                ctrl_check(1'b1, hs);

            col = col + 1;
            if (col == H_TOTAL) begin
                col = 0;
                if (cur_active) begin
                    ltype[L] = T_ACTIVE;
                    n_act    = n_act + 1;
                end else if (line_vs) begin
                    ltype[L] = T_VSYNC;
                    n_vs     = n_vs + 1;
                end else begin
                    ltype[L] = T_BLANK;
                    n_blank  = n_blank + 1;
                end
                L = L + 1;
                if (L == V_TOTAL) report_and_finish;
            end
        end
    endtask

    task take_word;
        begin
            wd0 = sr0;                     // channel 0 = blue
            wd1 = sr1;                     // channel 1 = green
            wd2 = sr2;                     // channel 2 = red
            words = words + 1;

            if (!anchored) begin
                // Anchor: the first word that is not a control symbol and has
                // at least four control words before it.  Inside an active
                // line the pixels are contiguous, so that has to be column 0.
                if (is_ctrl(wd0) && is_ctrl(wd1) && is_ctrl(wd2))
                    ctrl_run = ctrl_run + 1;
                else begin
                    if (ctrl_run >= 4) begin
                        anchored = 1'b1;
                        L = 0;
                        col = 0;
                        $display("INFO frame anchored at the first active pixel (%0d words in)", words);
                    end
                    ctrl_run = 0;
                end
            end

            if (anchored) consume;
        end
    endtask

    // ------------------------------------------------------------------
    // Frame check: 525 line types, cyclically.
    // ------------------------------------------------------------------
    function integer ltype_at;             // cyclic index into ltype[]
        input integer i;
        begin
            ltype_at = ltype[((i % V_TOTAL) + V_TOTAL) % V_TOTAL];
        end
    endfunction

    task report_and_finish;
        integer i, v0, bad;
        begin
            done = 1'b1;

            if (n_vs != V_SYNC)
                begin err = err + 1;
                      $display("FAIL %0d vsync lines, expected %0d", n_vs, V_SYNC); end
            if (n_act != V_ACTIVE)
                begin err = err + 1;
                      $display("FAIL %0d active lines, expected %0d", n_act, V_ACTIVE); end
            if (n_blank != V_FRONT + V_BACK)
                begin err = err + 1;
                      $display("FAIL %0d blank lines, expected %0d", n_blank, V_FRONT + V_BACK); end
            if (px != V_ACTIVE * H_ACTIVE)
                begin err = err + 1;
                      $display("FAIL %0d pixels decoded, expected %0d", px, V_ACTIVE * H_ACTIVE); end

            v0 = -1;
            for (i = 0; i < V_TOTAL && v0 < 0; i = i + 1)
                if (ltype[i] == T_VSYNC) v0 = i;

            if (v0 < 0) begin
                err = err + 1;
                $display("FAIL no vsync line anywhere in the frame");
            end else begin
                // Starting at the first vsync line and walking cyclically, the
                // frame must be: vsync x2, blank x33, active x480, blank x10.
                bad = 0;
                for (i = 0; i < V_SYNC; i = i + 1)
                    if (ltype_at(v0 + i) != T_VSYNC) bad = bad + 1;
                for (i = 0; i < V_BACK; i = i + 1)
                    if (ltype_at(v0 + V_SYNC + i) != T_BLANK) bad = bad + 1;
                for (i = 0; i < V_ACTIVE; i = i + 1)
                    if (ltype_at(v0 + V_SYNC + V_BACK + i) != T_ACTIVE) bad = bad + 1;
                for (i = 0; i < V_FRONT; i = i + 1)
                    if (ltype_at(v0 + V_SYNC + V_BACK + V_ACTIVE + i) != T_BLANK) bad = bad + 1;
                if (bad != 0) begin
                    err = err + 1;
                    $display("FAIL frame structure: %0d of %0d lines are not in the",
                             bad, V_TOTAL);
                    $display("     480 active / 10 front / 2 vsync / 33 back order");
                end else
                    $display("PASS frame structure: 2 vsync / 33 back / 480 active / 10 front, x %0d words",
                             H_TOTAL);
            end

            if (err == 0) begin
                $display("PASS all %0d pixels of %0d lines decode to the bar pattern",
                         px, V_ACTIVE);
                $display("PASS hsync on columns %0d..%0d of every line, %0d words of blanking",
                         HS_START, HS_END - 1, H_TOTAL - H_ACTIVE);
                $display("INFO %0d words decoded, %0d bit samples, t=%0t", words, nsamp, $time);
                $display("ALL HDMI_FRAME TESTS PASSED");
            end else
                $fatal(1, "HDMI_FRAME FAILED");
            $finish;
        end
    endtask

    // ------------------------------------------------------------------
    // Start / watchdog
    // ------------------------------------------------------------------
    initial begin
        @(posedge dut.locked);
        #200;
        armed = 1'b1;
    end

    initial begin
        #25_000_000;                      // one frame is 16.8 ms
        if (!done) begin
            $display("FAIL frame never completed (%0d words decoded, %0d samples)", words, nsamp);
            $fatal(1, "HDMI_FRAME TIMEOUT");
        end
    end

endmodule
