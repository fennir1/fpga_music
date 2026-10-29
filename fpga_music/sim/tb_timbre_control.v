`timescale 1ns/1ps
// timbre_control 的按键循环检查：
//   ENABLE_GUITAR=0：0→1→2→3→4→5→0（顶层面线之前的行为，不能变）
//   ENABLE_GUITAR=1：0→1→2→3→4→5→7→0（7 是拨弦物理建模）
// 跑法：iverilog -g2005 -s tb_timbre_control -o tb_tc.vvp tb_timbre_control.v \
//         ../src/controls/timbre_control.v && vvp tb_tc.vvp
module tb_timbre_control;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg press = 1'b0;

    always #10 clk = ~clk;

    wire [2:0] sel_plain, sel_guitar;

    timbre_control #(.DEFAULT_TIMBRE(3'd0), .ENABLE_GUITAR(0)) u_plain (
        .clk(clk), .rst_n(rst_n), .timbre_press(press), .timbre_sel(sel_plain)
    );
    timbre_control #(.DEFAULT_TIMBRE(3'd0), .ENABLE_GUITAR(1)) u_guitar (
        .clk(clk), .rst_n(rst_n), .timbre_press(press), .timbre_sel(sel_guitar)
    );

    integer errors = 0;
    integer i;

    task step;
        begin
            @(negedge clk) press = 1'b1;
            @(negedge clk) press = 1'b0;
            @(negedge clk);
        end
    endtask

    task expect_plain(input [2:0] e);
        begin
            if (sel_plain !== e) begin
                $display("** 普通模式第 %0d 次按键：期望 %0d，实际 %0d", i, e, sel_plain);
                errors = errors + 1;
            end
        end
    endtask

    task expect_guitar(input [2:0] e);
        begin
            if (sel_guitar !== e) begin
                $display("** 拨弦模式第 %0d 次按键：期望 %0d，实际 %0d", i, e, sel_guitar);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        rst_n <= 1'b1;
        @(negedge clk);

        expect_plain(3'd0);
        expect_guitar(3'd0);

        for (i = 1; i <= 6; i = i + 1) begin
            step;
            expect_plain(i % 6);                    // 0..5 然后回 0
            expect_guitar(i <= 5 ? i[2:0] : 3'd7);  // 0..5 然后 7
        end
        step;                                       // 第 7 次：0->1，7->0
        expect_plain(3'd1);
        expect_guitar(3'd0);

        if (errors == 0) $display("ALL TIMBRE_CONTROL TESTS PASSED");
        else             $display("TIMBRE_CONTROL TESTS FAILED: %0d 处", errors);
        $finish;
    end
endmodule
