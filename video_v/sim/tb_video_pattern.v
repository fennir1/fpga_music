`timescale 1ns/1ps
// ============================================================================
// tb_video_pattern.v -- colour bar generator regression.
//
// video_pattern is combinational by contract, so the test just drives (x, y,
// de) and samples RGB one time step later.  Bar boundaries are checked on both
// sides: the last pixel of one bar and the first pixel of the next.
// ============================================================================
module tb_video_pattern;

    reg  [11:0] x  = 12'd0;
    reg  [11:0] y  = 12'd0;
    reg         de = 1'b0;
    wire [7:0]  r, g, b;

    integer errors;

    video_pattern #(
        .H_ACTIVE(640),
        .V_ACTIVE(480)
    ) dut (
        .x(x), .y(y), .de(de),
        .r(r), .g(g), .b(b)
    );

    task check;
        input [11:0]       xx;
        input [11:0]       yy;
        input              dde;
        input [7:0]        er;
        input [7:0]        eg;
        input [7:0]        eb;
        input [8*16-1:0]   label;
        begin
            x = xx; y = yy; de = dde;
            #1;
            if (r !== er || g !== eg || b !== eb) begin
                errors = errors + 1;
                $display("FAIL [%0s] x=%0d y=%0d de=%0b -> %02h %02h %02h, expected %02h %02h %02h",
                         label, xx, yy, dde, r, g, b, er, eg, eb);
            end
        end
    endtask

    initial begin
        $dumpfile("tb_video_pattern.vcd");
        $dumpvars(0, tb_video_pattern);

        errors = 0;

        // white / yellow / cyan / green / magenta / red / blue / dark grey
        check(  0,   0, 1'b1, 8'hFF, 8'hFF, 8'hFF, "bar0 white");
        check( 79, 479, 1'b1, 8'hFF, 8'hFF, 8'hFF, "bar0 last");

        check( 80,   0, 1'b1, 8'hFF, 8'hFF, 8'h00, "bar1 yellow");
        check(159,   0, 1'b1, 8'hFF, 8'hFF, 8'h00, "bar1 last");

        check(160,   0, 1'b1, 8'h00, 8'hFF, 8'hFF, "bar2 cyan");
        check(239,   0, 1'b1, 8'h00, 8'hFF, 8'hFF, "bar2 last");

        check(240,   0, 1'b1, 8'h00, 8'hFF, 8'h00, "bar3 green");
        check(319,   0, 1'b1, 8'h00, 8'hFF, 8'h00, "bar3 last");

        check(320,   0, 1'b1, 8'hFF, 8'h00, 8'hFF, "bar4 magenta");
        check(399,   0, 1'b1, 8'hFF, 8'h00, 8'hFF, "bar4 last");

        check(400,   0, 1'b1, 8'hFF, 8'h00, 8'h00, "bar5 red");
        check(479,   0, 1'b1, 8'hFF, 8'h00, 8'h00, "bar5 last");

        check(480,   0, 1'b1, 8'h00, 8'h00, 8'hFF, "bar6 blue");
        check(559,   0, 1'b1, 8'h00, 8'h00, 8'hFF, "bar6 last");

        check(560,   0, 1'b1, 8'h20, 8'h20, 8'h20, "bar7 grey");
        check(639, 479, 1'b1, 8'h20, 8'h20, 8'h20, "bar7 last");

        // black outside the active window
        check(  0,   0, 1'b0, 8'h00, 8'h00, 8'h00, "de=0");
        check(700,   0, 1'b0, 8'h00, 8'h00, 8'h00, "h blank");
        check(  0, 500, 1'b0, 8'h00, 8'h00, 8'h00, "v blank");

        if (errors == 0)
            $display("ALL VIDEO_PATTERN TESTS PASSED");
        else
            $fatal(1, "VIDEO_PATTERN FAILED");

        $finish;
    end

endmodule
