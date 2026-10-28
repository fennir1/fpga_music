`timescale 1ns/1ps
// test_mode_control 自检：进入/退出时序、锁存、单键不触发、输出选择。
// 仿真用 HOLD_CYCLES=50，真实值 75e6（1.5 s @ 50 MHz）。
module tb_test_mode_control;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg timbre_held = 1'b0;
    reg vibrato_held = 1'b0;
    reg [2:0] timbre_sel_in = 3'd3;

    wire test_mode;
    wire [2:0] timbre_sel_out;
    wire fx_bypass;
    wire vibrato_disable;

    integer errors = 0;

    always #10 clk = ~clk;

    test_mode_control #(
        .HOLD_CYCLES(50),
        .TEST_TIMBRE(3'd6)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .timbre_held(timbre_held), .vibrato_held(vibrato_held),
        .timbre_sel_in(timbre_sel_in),
        .test_mode(test_mode),
        .timbre_sel_out(timbre_sel_out),
        .fx_bypass(fx_bypass),
        .vibrato_disable(vibrato_disable)
    );

    task expect_mode;
        input exp_mode;
        input [8*40-1:0] label;
        begin
            #1;
            if (test_mode !== exp_mode) begin
                $display("FAIL %0s: test_mode=%b expected %b (count=%0d latched=%b)",
                    label, test_mode, exp_mode, dut.hold_count, dut.latched);
                errors = errors + 1;
            end
        end
    endtask

    task press_both;
        begin
            @(negedge clk);
            timbre_held = 1'b1;
            vibrato_held = 1'b1;
        end
    endtask

    task release_both;
        begin
            @(negedge clk);
            timbre_held = 1'b0;
            vibrato_held = 1'b0;
        end
    endtask

    initial begin
        // 1. 复位后默认关闭，输出跟随输入。
        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);
        expect_mode(1'b0, "reset default");
        #1;
        if (timbre_sel_out !== 3'd3 || fx_bypass !== 1'b0 || vibrato_disable !== 1'b0) begin
            $display("FAIL idle outputs: timbre=%0d fx=%b vib=%b",
                timbre_sel_out, fx_bypass, vibrato_disable);
            errors = errors + 1;
        end

        // 2. 只按一个键不触发，计数保持 0。
        @(negedge clk);
        timbre_held = 1'b1;
        repeat (200) @(posedge clk);
        expect_mode(1'b0, "single key");
        #1;
        if (dut.hold_count !== 0) begin
            $display("FAIL single key: hold_count=%0d expected 0", dut.hold_count);
            errors = errors + 1;
        end
        @(negedge clk);
        timbre_held = 1'b0;

        // 3. 两键同时按住 49 拍还不翻转，第 50 拍翻转。
        press_both();
        repeat (49) @(posedge clk);
        expect_mode(1'b0, "hold 49 cycles");
        @(posedge clk);
        expect_mode(1'b1, "hold 50 cycles");

        // 4. 测试模式下输出被强制：音色 6、旁路效果器、关颤音。
        #1;
        if (timbre_sel_out !== 3'd6 || fx_bypass !== 1'b1 || vibrato_disable !== 1'b1) begin
            $display("FAIL test outputs: timbre=%0d fx=%b vib=%b",
                timbre_sel_out, fx_bypass, vibrato_disable);
            errors = errors + 1;
        end

        // 5. 继续按住不重复翻转，计数饱和在 49。
        repeat (200) @(posedge clk);
        expect_mode(1'b1, "still held");
        #1;
        if (dut.hold_count !== 49) begin
            $display("FAIL saturation: hold_count=%0d expected 49", dut.hold_count);
            errors = errors + 1;
        end

        // 6. 松开再按满 50 拍，退出测试模式。
        release_both();
        repeat (2) @(posedge clk);
        #1;
        if (dut.hold_count !== 0 || dut.latched !== 1'b0) begin
            $display("FAIL release: hold_count=%0d latched=%b", dut.hold_count, dut.latched);
            errors = errors + 1;
        end
        press_both();
        repeat (50) @(posedge clk);
        expect_mode(1'b0, "second hold 50 cycles");
        #1;
        if (timbre_sel_out !== 3'd3 || fx_bypass !== 1'b0 || vibrato_disable !== 1'b0) begin
            $display("FAIL restored outputs: timbre=%0d fx=%b vib=%b",
                timbre_sel_out, fx_bypass, vibrato_disable);
            errors = errors + 1;
        end

        // 7. 关闭时音色跟随按钮输入变化。
        release_both();
        repeat (2) @(posedge clk);
        timbre_sel_in = 3'd2;
        #1;
        if (timbre_sel_out !== 3'd2) begin
            $display("FAIL follow input: timbre=%0d expected 2", timbre_sel_out);
            errors = errors + 1;
        end

        if (errors == 0) $display("PASS: test mode control");
        else             $display("FAILED with %0d error(s)", errors);
        $finish;
    end
endmodule
