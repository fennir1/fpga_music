`timescale 1ns/1ps
// song_control 的模块级 TB：短按换曲、长按播放/暂停、长按松手不换曲。
`define CHECK(tag, got, exp) \
    if ((got) !== (exp)) begin \
        $display("** %0s：期望 %0d，实际 %0d", tag, (exp), (got)); \
        errors = errors + 1; \
    end

module tb_song_control;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg button_in = 1'b0;

    wire [3:0] song_sel;
    wire       auto_play, restart_pulse;

    always #10 clk = ~clk;

    song_control #(
        .DEBOUNCE_CYCLES(4),
        .HOLD_CYCLES(20),
        .PRESSED_LEVEL(1'b1),
        .SONG_COUNT(4)
    ) dut (
        .clk(clk), .rst_n(rst_n), .button_in(button_in),
        .song_sel(song_sel), .auto_play(auto_play), .restart_pulse(restart_pulse)
    );

    integer errors = 0;
    integer i;


    // 按住 hold_cycles 个时钟，返回期间 restart_pulse 出现次数
    task press(input integer hold_cycles);
        begin
            button_in = 1'b1;
            for (i = 0; i < hold_cycles; i = i + 1) @(posedge clk);
            button_in = 1'b0;
            for (i = 0; i < 24; i = i + 1) begin
                @(posedge clk);
            end
        end
    endtask

    // 监视 restart_pulse 宽度
    integer restart_seen = 0;
    reg     restart_d = 1'b0;
    always @(posedge clk) begin
        if (rst_n && restart_pulse) restart_seen = restart_seen + 1;
        restart_d <= restart_pulse;
    end

    initial begin
        repeat (4) @(posedge clk);
        rst_n <= 1'b1;
        repeat (6) @(posedge clk);

        `CHECK("上电曲目号", {12'd0, song_sel}, 16'd0);
        `CHECK("上电不自动演奏", {15'd0, auto_play}, 16'd0);

        // 1) 短按一次：换到第 2 首，并给一次 restart
        press(8);
        `CHECK("短按后曲目号", {12'd0, song_sel}, 16'd1);
        `CHECK("短按不启动演奏", {15'd0, auto_play}, 16'd0);
        `CHECK("短按后 restart 次数", {15'd0, restart_seen}, 16'd1);

        // 2) 再短按三次：1->2->3->0，循环
        press(8);
        `CHECK("第二次短按", {12'd0, song_sel}, 16'd2);
        press(8);
        `CHECK("第三次短按", {12'd0, song_sel}, 16'd3);
        press(8);
        `CHECK("第四次短按回到第 1 首", {12'd0, song_sel}, 16'd0);
        `CHECK("四次换曲的 restart 次数", {15'd0, restart_seen}, 16'd4);

        // 3) 长按：按满 20 拍时启动演奏，松手不换曲
        press(30);
        `CHECK("长按后自动演奏", {15'd0, auto_play}, 16'd1);
        `CHECK("长按不换曲", {12'd0, song_sel}, 16'd0);
        `CHECK("长按不产生 restart", {15'd0, restart_seen}, 16'd4);

        // 4) 再长按：暂停，曲目号不变
        press(30);
        `CHECK("再次长按后暂停", {15'd0, auto_play}, 16'd0);
        `CHECK("暂停不换曲", {12'd0, song_sel}, 16'd0);

        // 5) 长按中途松开（不足 20 拍）：按短按处理，换曲
        press(12);
        `CHECK("不足长按时长按短按处理", {12'd0, song_sel}, 16'd1);
        `CHECK("不足长时演奏状态不变", {15'd0, auto_play}, 16'd0);

        // 6) 上电自动演奏选项
        $display("restart 脉冲总数：%0d", restart_seen);
        if (restart_seen !== 5) begin
            $display("** restart 脉冲总数应为 5，实际 %0d", restart_seen);
            errors = errors + 1;
        end

        if (errors == 0) $display("ALL SONG_CONTROL TESTS PASSED");
        else             $display("SONG_CONTROL TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #2_000_000;
        $display("** 仿真超时");
        $finish;
    end
endmodule
