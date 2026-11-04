`timescale 1ns/1ps
// music_note_strip 的模块级 TB：
//   1) 12 个键 -> 灯带像素的蛇形映射（下排 7 颗 + 上排 5 颗反向）
//   2) live（绿）/ guide（蓝）两种取色
//   3) 板载像素 0 的状态色
//   4) music_argb_ws2812 实际发出的帧：312 位，首像素内容正确
`define PIX(p) dut.colors_q[WIDTH-1-(p)*24 -: 24]

module tb_music_note_strip;
    localparam integer PIXELS = 13;
    localparam integer WIDTH  = PIXELS*24;
    localparam integer TOTAL  = WIDTH;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg guide_mode = 1'b0;
    reg [11:0] live_keys = 12'd0;
    reg [11:0] guide_keys = 12'd0;
    reg [23:0] status_grb = 24'd0;
    wire pin;

    always #10 clk = ~clk;

    music_note_strip #(.REFRESH_CYCLES(2000)) dut (
        .clk(clk), .rst_n(rst_n), .guide_mode(guide_mode),
        .live_keys(live_keys), .guide_keys(guide_keys),
        .status_grb(status_grb), .pin(pin)
    );

    // 键号（半音）0..11 = C C# D D# E F F# G G# A A# B
    // 像素 1..7 = 下排 C D E F G A B；像素 8..12 = 上排 A# G# F# D# C#
    integer expected_pix [0:11];
    integer k, p, lit, errors = 0;

    // 驱动端口后等 3 拍：输入寄存器、colors_d、colors_q 全部稳定
    task drive;
        begin
            repeat (3) @(posedge clk);
            #1;
        end
    endtask

    // 只有 expected_pix[key] 这一颗键灯亮，且颜色正确
    task check_single;
        input integer key;
        input [23:0] exp_color;
        begin
            lit = 0;
            for (p = 1; p < PIXELS; p = p + 1)
                if (`PIX(p) !== 24'd0) lit = lit + 1;
            if (lit !== 1) begin
                $display("** 键 %0d：应只有 1 颗键灯亮，实际 %0d 颗", key, lit);
                errors = errors + 1;
            end
            if (`PIX(expected_pix[key]) !== exp_color) begin
                $display("** 键 %0d：像素 %0d 期望 %h，实际 %h",
                         key, expected_pix[key], exp_color, `PIX(expected_pix[key]));
                errors = errors + 1;
            end
        end
    endtask

    // ---- WS2812 帧解码：只在帧间复位间隔（>=2000 拍低电平）之后开始收 ----
    integer high_cnt = 0, low_run = 0, bit_cnt = 0, frames = 0, i;
    reg armed = 1'b0, pin_d = 1'b0;
    reg [TOTAL-1:0] got = 0;

    always @(posedge clk) begin
        if (rst_n) begin
            if (!pin) begin
                low_run = low_run + 1;
                if (low_run >= 2000) armed = 1'b1;
                if (armed && pin_d) begin          // 下降沿：一位结束
                    if (bit_cnt < TOTAL) got[TOTAL-1-bit_cnt] = (high_cnt >= 30);
                    bit_cnt = bit_cnt + 1;
                    if (bit_cnt == TOTAL) begin
                        frames = frames + 1;
                        bit_cnt = 0;
                    end
                    high_cnt = 0;
                end
            end else begin
                low_run = 0;
                if (armed) high_cnt = high_cnt + 1;
            end
            pin_d = pin;
        end
    end

    initial begin
        expected_pix[0]  = 1;   // C   -> 下排第 1 颗
        expected_pix[1]  = 12;  // C#  -> 上排最左
        expected_pix[2]  = 2;   // D
        expected_pix[3]  = 11;  // D#
        expected_pix[4]  = 3;   // E
        expected_pix[5]  = 4;   // F
        expected_pix[6]  = 10;  // F#
        expected_pix[7]  = 5;   // G
        expected_pix[8]  = 9;   // G#
        expected_pix[9]  = 6;   // A
        expected_pix[10] = 8;   // A#
        expected_pix[11] = 7;   // B

        repeat (2) @(posedge clk);
        rst_n <= 1'b1;
        #1;

        // 0) 待机：12 颗键灯全灭，板载像素 0 = 状态色
        status_grb = 24'h080000;
        drive;
        for (p = 1; p < PIXELS; p = p + 1)
            if (`PIX(p) !== 24'd0) begin
                $display("** 待机：像素 %0d 应为 0，实际 %h", p, `PIX(p));
                errors = errors + 1;
            end
        if (`PIX(0) !== 24'h080000) begin
            $display("** 板载像素：期望 %h，实际 %h", 24'h080000, `PIX(0));
            errors = errors + 1;
        end

        // 1) live 模式：每个键单独按 -> 绿色 080000
        guide_mode = 1'b0;
        for (k = 0; k < 12; k = k + 1) begin
            live_keys = 12'd1 << k;
            drive;
            check_single(k, 24'h080000);
        end

        // 2) guide 模式：每个键单独提示 -> 蓝色 000008
        live_keys = 12'd0;
        guide_mode = 1'b1;
        for (k = 0; k < 12; k = k + 1) begin
            guide_keys = 12'd1 << k;
            drive;
            check_single(k, 24'h000008);
        end

        // 3) guide 模式下手指也按着：只显示 guide 目标，不叠加 live
        guide_keys = 12'd0;
        live_keys  = 12'd1;
        guide_mode = 1'b1;
        drive;
        for (p = 1; p < PIXELS; p = p + 1)
            if (`PIX(p) !== 24'd0) begin
                $display("** guide 模式不叠加 live：像素 %0d 应为 0，实际 %h", p, `PIX(p));
                errors = errors + 1;
            end

        // 4) 交给 WS2812 解码：固定图案，等两帧
        guide_mode = 1'b0;
        live_keys  = 12'd0;
        guide_keys = 12'd0;
        status_grb = 24'h000800;
        drive;

        wait (frames >= 2);
        @(posedge clk); #1;

        if (got[TOTAL-1 -: 24] !== 24'h000800) begin
            $display("** WS2812 首像素：期望 %h，实际 %h", 24'h000800, got[TOTAL-1 -: 24]);
            errors = errors + 1;
        end
        lit = 0;
        for (i = 24; i < TOTAL; i = i + 1)
            if (got[TOTAL-1-i] !== 1'b0) lit = lit + 1;
        if (lit !== 0) begin
            $display("** WS2812 首像素之后有 %0d 位应为 0", lit);
            errors = errors + 1;
        end

        $display("映射表：键 0..11 -> 像素 %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                 expected_pix[0], expected_pix[1], expected_pix[2], expected_pix[3],
                 expected_pix[4], expected_pix[5], expected_pix[6], expected_pix[7],
                 expected_pix[8], expected_pix[9], expected_pix[10], expected_pix[11]);
        $display("WS2812：收到 %0d 帧", frames);

        if (errors == 0) $display("ALL MUSIC_NOTE_STRIP TESTS PASSED");
        else             $display("MUSIC_NOTE_STRIP TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #5_000_000;
        $display("** 仿真超时（收到 %0d 帧，%0d 位）", frames, bit_cnt);
        $finish;
    end
endmodule
