`timescale 1ns/1ps
// ws2812_chain 的模块级 TB：位序、脉宽、帧间锁存间隔。
// 用 PIXELS=2 缩短仿真，帧内容选成 0/1 明显的图案。
module tb_ws2812_chain;
    localparam integer PIXELS = 2;
    localparam integer TOTAL  = PIXELS * 24;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg [PIXELS*24-1:0] frame;
    wire pin;

    always #10 clk = ~clk;

    ws2812_chain #(.PIXELS(PIXELS)) dut (
        .clk(clk), .rst_n(rst_n), .frame(frame), .pin(pin)
    );

    // pixel0 = G=0x80 R=0x00 B=0x01；pixel1 = G=0x00 R=0xFF B=0x00
    reg [TOTAL-1:0] expected = 48'h80_00_01_00_FF_00;

    integer errors = 0;
    integer high_cnt = 0;
    integer low_run = 0;
    integer max_low = 0;
    integer bit_cnt = 0;
    integer frames = 0;
    integer i;
    reg [TOTAL-1:0] got;

    always @(posedge clk) begin
        if (rst_n) begin
            if (pin) begin
                // 帧间低电平：只统计第一帧之后的间隔
                if (frames >= 1 && low_run > max_low) max_low = low_run;
                low_run = 0;
                if (bit_cnt == TOTAL) bit_cnt = 0;   // 新一帧
                high_cnt = high_cnt + 1;
            end else begin
                low_run = low_run + 1;
                if (high_cnt > 0) begin
                    if (bit_cnt < TOTAL) got[TOTAL-1-bit_cnt] = (high_cnt >= 30);
                    bit_cnt = bit_cnt + 1;
                    if (bit_cnt == TOTAL) frames = frames + 1;
                    high_cnt = 0;
                end
            end
        end
    end

    initial begin
        frame = {24'h00FF00, 24'h800001};
        repeat (4) @(posedge clk);
        rst_n <= 1'b1;

        repeat (50000) @(posedge clk);

        $display("收到 %0d 帧，位指针 %0d，帧间最长低电平 %0d 拍", frames, bit_cnt, max_low);

        for (i = 0; i < TOTAL; i = i + 1) begin
            if (got[TOTAL-1-i] !== expected[TOTAL-1-i]) begin
                $display("** 第 %0d 位：期望 %b，实际 %b",
                         i, expected[TOTAL-1-i], got[TOTAL-1-i]);
                errors = errors + 1;
            end
        end

        if (frames < 2) begin
            $display("** 50000 拍内应至少发出 2 帧，实际 %0d", frames);
            errors = errors + 1;
        end
        if (max_low < 15000) begin
            $display("** 帧间低电平只有 %0d 拍，少于 15000", max_low);
            errors = errors + 1;
        end

        if (errors == 0) $display("ALL WS2812_CHAIN TESTS PASSED");
        else             $display("WS2812_CHAIN TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #2_000_000;
        $display("** 仿真超时（只发了 %0d 帧）", frames);
        $finish;
    end
endmodule
