`timescale 1ns/1ps
// ============================================================================
// lcd_spi_tx.v -- ST7789 用的 4 线 SPI 字节发送器（SPI 模式 0，高位先出）
//
// 由队友（王艺涵）的 LCD 测试工程移植，逻辑未改，只补了中文注释。
//
// 时序：
//   sclk 空闲为低（模式 0），上升沿采样，MOSI 在下降沿换数据
//   一个时钟位占 HALF_CYCLES 个 sys_clk：先低半拍，再高半拍
//   所以 SCLK 频率 = CLK_HZ / (2 * HALF_CYCLES)
//   默认 HALF_CYCLES=4、CLK=50MHz -> 6.25 MHz，整屏 240x320 约 0.39 秒
//
// 片选：
//   每发一个字节拉低一次 cs_n，发完立刻释放。ST7789 支持这种"按字节发"，
//   所以这里不需要维护跨字节的 CS 状态。
//
// 握手：
//   start 拉高一拍开始发送，busy 期间忽略 start；
//   发完最后一位后 done 给一拍高脉冲。
// ============================================================================
module lcd_spi_tx #(
    parameter integer HALF_CYCLES = 4     // 半个 SCLK 周期占几个 sys_clk
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,              // 一拍脉冲：开始发 data
    input  wire       dc_in,              // 1=数据，0=命令；发送期间保持不变
    input  wire [7:0] data,               // 要发的字节，高位先出
    output reg        busy,               // 正在发送
    output reg        done,               // 发送完成，一拍脉冲
    output reg        sclk,
    output reg        mosi,
    output reg        cs_n,
    output reg        dc
);
    // 半周期计数器位宽：HALF_CYCLES=4 时只要 2 位
    localparam integer CW = (HALF_CYCLES > 1) ? $clog2(HALF_CYCLES) : 1;

    reg [CW-1:0] count;      // 半周期内计数
    reg [7:0]    shift;      // 移位寄存器，最高位就是当前要发的位
    reg [2:0]    bit_index;  // 还剩几位没发，7..0
    reg          finishing;  // 最后一位已经发完，等一个半周期就收 CS

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy <= 1'b0;  done <= 1'b0;
            sclk <= 1'b0;  mosi <= 1'b0;  cs_n <= 1'b1;  dc <= 1'b0;
            count <= 0;  shift <= 0;  bit_index <= 0;  finishing <= 1'b0;
        end else begin
            done <= 1'b0;

            if (!busy) begin
                // 空闲：等 start
                if (start) begin
                    busy      <= 1'b1;
                    cs_n      <= 1'b0;          // 本字节片选拉低
                    dc        <= dc_in;
                    mosi      <= data[7];       // 先把最高位摆到 MOSI 上
                    shift     <= data;
                    bit_index <= 3'd7;
                    count     <= 0;
                    finishing <= 1'b0;
                    sclk      <= 1'b0;
                end
            end else if (count == HALF_CYCLES-1) begin
                // 半个 SCLK 周期到了，翻转一次
                count <= 0;
                if (finishing) begin
                    cs_n  <= 1'b1;              // 整字节发完，释放片选
                    busy  <= 1'b0;
                    done  <= 1'b1;
                end else if (!sclk) begin
                    sclk  <= 1'b1;              // 低 -> 高，接收端在这一沿采样
                end else begin
                    sclk  <= 1'b0;              // 高 -> 低，换下一位数据
                    if (bit_index == 3'd0) begin
                        finishing <= 1'b1;      // 第 0 位已发完，再等半个周期收尾
                    end else begin
                        bit_index <= bit_index - 1'b1;
                        shift     <= {shift[6:0], 1'b0};
                        mosi      <= shift[6];  // 下一位提前摆好
                    end
                end
            end else begin
                count <= count + 1'b1;
            end
        end
    end
endmodule
