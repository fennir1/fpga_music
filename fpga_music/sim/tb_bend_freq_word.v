`timescale 1ns/1ps
// tb_bend_freq_word.v -- 检查弯音比例、正负对称和直通。
module tb_bend_freq_word;
    reg clk = 0, rst_n = 0;
    reg  [31:0] base;
    reg signed [15:0] bend;
    wire [31:0] bent;

    integer errors = 0;
    integer i;

    always #10 clk = ~clk; // 50 MHz

    bend_freq_word dut(.clk(clk), .rst_n(rst_n),
                       .base_freq_word(base), .bend_q15(bend),
                       .bent_freq_word(bent));

    // 参考模型：base + ((base >> 8) * bend) >> 7
    function [31:0] expect_bent;
        input [31:0] b;
        input signed [15:0] d;
        reg signed [63:0] delta;
        begin
            delta = $signed({1'b0, b[31:8]}) * $signed(d);
            delta = delta >>> 7;
            expect_bent = b + delta[31:0];
        end
    endfunction

    task check;
        input [31:0] b;
        input signed [15:0] d;
        input [8*24-1:0] name;
        reg [31:0] exp, got;
        begin
            base = b; bend = d;
            @(posedge clk); #1;
            exp = expect_bent(b, d);
            got = bent;
            if (got > exp + 2 || got + 2 < exp) begin
                $display("FAIL %0s: base=%0d bend=%0d got=%0d exp=%0d",
                         name, b, d, got, exp);
                errors = errors + 1;
            end else begin
                $display("ok   %0s: base=%0d bend=%0d out=%0d (exp %0d)",
                         name, b, d, got, exp);
            end
        end
    endtask

    initial begin
        base = 32'd23410879; bend = 0;
        repeat (3) @(posedge clk);
        rst_n = 1;
        repeat (2) @(posedge clk);

        check(32'd23410879, 16'sd0,    "C4 no bend");
        check(32'd23410879, 16'sd4014, "C4 bend up");
        check(32'd23410879, -16'sd4014,"C4 bend down");
        check(32'd1463116,  16'sd4014, "C0 bend up");
        check(32'd1000000000,16'sd4014,"high note bend");
        check(32'd23410879, 16'sd2007, "half bend");

        if (errors == 0) $display("PASS: bend_freq_word");
        else             $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
