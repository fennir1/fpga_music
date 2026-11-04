`timescale 1ns/1ps
// test_mode_control 自检：组合键进入/退出、锁存、单键不触发、
// key_entry_enable 禁止、蓝牙 M 命令优先级。
// 仿真用 HOLD_CYCLES=50，真实值 75e6（1.5 s @ 50 MHz）。
module tb_test_mode_control;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg timbre_held = 1'b0;
    reg vibrato_held = 1'b0;
    reg key_entry_enable = 1'b1;
    reg bt_set = 1'b0;
    reg bt_value = 1'b0;

    wire test_mode;

    integer errors = 0;

    always #10 clk = ~clk;

    test_mode_control #(
        .HOLD_CYCLES(50)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .timbre_held(timbre_held), .vibrato_held(vibrato_held),
        .key_entry_enable(key_entry_enable),
        .bt_set(bt_set), .bt_value(bt_value),
        .test_mode(test_mode)
    );

    task expect_mode;
        input exp_mode;
        input [8*48-1:0] label;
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

    task pulse_bt;
        input val;
        begin
            @(negedge clk);
            bt_value = val;
            bt_set = 1'b1;
            @(negedge clk);
            bt_set = 1'b0;
        end
    endtask

    initial begin
        // 1. 复位后默认关闭。
        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);
        expect_mode(1'b0, "reset default");

        // 2. 只按一个键不触发，计数保持 0。
        @(negedge clk);
        timbre_held = 1'b1;
        repeat (100) @(posedge clk);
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

        // 4. 继续按住不重复翻转，计数饱和。
        repeat (100) @(posedge clk);
        expect_mode(1'b1, "still held");
        #1;
        if (dut.hold_count !== 49 || dut.latched !== 1'b1) begin
            $display("FAIL saturation: hold_count=%0d latched=%b",
                dut.hold_count, dut.latched);
            errors = errors + 1;
        end

        // 5. 松开再按满 50 拍，退出测试模式。
        release_both();
        repeat (2) @(posedge clk);
        #1;
        if (dut.hold_count !== 0 || dut.latched !== 1'b0) begin
            $display("FAIL release: hold_count=%0d latched=%b",
                dut.hold_count, dut.latched);
            errors = errors + 1;
        end
        press_both();
        repeat (50) @(posedge clk);
        expect_mode(1'b0, "second hold 50 cycles");
        release_both();
        repeat (2) @(posedge clk);

        // 6. 蓝牙命令直接置位/清零。
        pulse_bt(1'b1);
        expect_mode(1'b1, "bt set 1");
        pulse_bt(1'b0);
        expect_mode(1'b0, "bt set 0");

        // 7. key_entry_enable=0 时组合键不触发。
        key_entry_enable = 1'b0;
        press_both();
        repeat (60) @(posedge clk);
        expect_mode(1'b0, "entry disabled");
        release_both();
        repeat (2) @(posedge clk);
        key_entry_enable = 1'b1;
        press_both();
        repeat (50) @(posedge clk);
        expect_mode(1'b1, "entry re-enabled");
        release_both();
        repeat (2) @(posedge clk);

        // 8. 按住组合键期间收到蓝牙命令：蓝牙优先，且本轮不再翻转。
        press_both();
        repeat (10) @(posedge clk);
        pulse_bt(1'b1);
        repeat (60) @(posedge clk);
        expect_mode(1'b1, "bt wins over held combo");
        release_both();
        repeat (2) @(posedge clk);
        pulse_bt(1'b0);
        expect_mode(1'b0, "bt clear after combo");

        if (errors == 0) $display("PASS: test mode control");
        else             $display("FAILED with %0d error(s)", errors);
        $finish;
    end
endmodule
