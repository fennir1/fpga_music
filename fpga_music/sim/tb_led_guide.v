`timescale 1ns/1ps
// led_guide 的模块级 TB：三种颜色优先级、亮度上限、板载拍灯。
`define CHECK(tag, got, exp) \
    if ((got) !== (exp)) begin \
        $display("** %0s：期望 %h，实际 %h", tag, (exp), (got)); \
        errors = errors + 1; \
    end

module tb_led_guide;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg auto_play = 1'b0;
    reg [23:0] status_grb = 24'd0;
    reg [11:0] key_gate = 12'd0, seq_gate = 12'd0;
    reg [83:0] seq_vels = 84'd0;
    reg [3:0] next_key0 = 4'hF, next_key1 = 4'hF;
    reg [15:0] ticks_to_next = 16'd1000;
    reg [5:0] beat_pos = 6'd20;

    wire [13*24-1:0] frame;

    always #10 clk = ~clk;

    led_guide #(
        .PIXELS(13), .MAX_LEVEL(40), .TOUCH_LEVEL(56),
        .LOOK_FAR_LEVEL(12), .LOOK_NEAR_LEVEL(32), .LOOK_NEAR_TICKS(12),
        .BEAT_FLASH_TICKS(6)
    ) dut (
        .clk(clk), .rst_n(rst_n), .auto_play(auto_play),
        .status_grb(status_grb),
        .key_gate(key_gate), .seq_gate(seq_gate), .seq_vels(seq_vels),
        .next_key0(next_key0), .next_key1(next_key1),
        .ticks_to_next(ticks_to_next), .beat_pos(beat_pos),
        .frame(frame)
    );

    integer errors = 0;

    initial begin
        repeat (2) @(posedge clk);
        rst_n <= 1'b1;
        #1;

        // 全灭
        `CHECK("待机键灯 1", frame[1*24 +: 24], 24'h000000)
        `CHECK("待机键灯 7", frame[7*24 +: 24], 24'h000000)
        `CHECK("待机板载灯（暗绿表示就绪）", frame[23:0], 24'h020200)

        // 1) 手指按住键 0：像素 1 蓝色，亮度 TOUCH_LEVEL
        key_gate[0] = 1'b1;
        #1;
        `CHECK("触摸键 0 的颜色", frame[1*24 +: 24], 24'h000038)
        `CHECK("触摸键 0 不影响像素 2", frame[2*24 +: 24], 24'h000000)

        // 2) 音序器键 5、力度 127：像素 6 绿色，被 MAX_LEVEL 截到 40
        seq_gate[5] = 1'b1;
        seq_vels[5*7 +: 7] = 7'd127;
        #1;
        `CHECK("自动音键 5 的颜色", frame[6*24 +: 24], 24'h280000)

        // 3) 音序器键 4、力度 60（>>1 = 30，不触顶）
        seq_gate[4] = 1'b1;
        seq_vels[4*7 +: 7] = 7'd60;
        #1;
        `CHECK("自动音键 4 的颜色", frame[5*24 +: 24], 24'h1E0000)

        // 4) 手指按住的键同时有自动音：蓝色优先
        seq_gate[0] = 1'b1;
        seq_vels[0*7 +: 7] = 7'd100;
        #1;
        `CHECK("触摸优先于自动音", frame[1*24 +: 24], 24'h000038)

        // 5) 预告音：远（琥珀暗）
        key_gate[0] = 1'b0; seq_gate[0] = 1'b0;
        seq_gate[4] = 1'b0; seq_gate[5] = 1'b0;
        next_key0 = 4'd9; next_key1 = 4'hF; ticks_to_next = 16'd500;
        #1;
        `CHECK("远预告的音色", frame[10*24 +: 24], 24'h060C00)

        // 6) 预告音：近（琥珀亮）
        ticks_to_next = 16'd5;
        #1;
        `CHECK("近预告的音色", frame[10*24 +: 24], 24'h102000)

        // 7) 板载灯：播放且拍头 → 亮；播放中拍尾 → 暗；暂停 → 暗绿
        auto_play = 1'b1; beat_pos = 6'd0;
        #1;
        `CHECK("拍头板载灯", frame[23:0], 24'hFF1000)
        beat_pos = 6'd20;
        #1;
        `CHECK("拍中板载灯", frame[23:0], 24'h080800)
        auto_play = 1'b0;
        #1;
        `CHECK("暂停板载灯", frame[23:0], 24'h020200)

        // 8) 故障颜色压过拍灯
        status_grb = 24'h000800;
        auto_play = 1'b1; beat_pos = 6'd0;
        #1;
        `CHECK("故障时板载灯", frame[23:0], 24'h000800)
        status_grb = 24'd0;

        if (errors == 0) $display("ALL LED_GUIDE TESTS PASSED");
        else             $display("LED_GUIDE TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #100_000;
        $display("** 仿真超时");
        $finish;
    end
endmodule
