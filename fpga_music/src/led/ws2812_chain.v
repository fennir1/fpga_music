`timescale 1ns/1ps
// ============================================================================
// ws2812_chain.v -- 多像素 WS2812 串行驱动（50 MHz）
//
// 与 status_rgb.v 同样的位时序：1.26 us/位，0 码高 360 ns、1 码高 700 ns，
// 帧间低电平 300 us 以上做锁存。差别是这里一次发 PIXELS 个像素。
//
// 帧总线布局：像素 n 占 frame[n*24 +: 24]，n=0 是离 FPGA 最近的那颗
// （板载 U15），依次向外。每像素 24 位按 G[7:0] R[7:0] B[7:0] 存放，
// 高位先发，与 WS2812 的 GRB 顺序一致。
//
// frame 在每帧开始（锁存间隔结束）时采样一次，所以上游可以随时改，
// 不会把一帧切两半。
// ============================================================================
module ws2812_chain #(
    parameter integer PIXELS       = 13,
    parameter integer BIT_CYCLES   = 63,     // 1.26 us @ 50 MHz
    parameter integer T0H_CYCLES   = 18,     // 360 ns
    parameter integer T1H_CYCLES   = 35,     // 700 ns
    parameter integer LATCH_CYCLES = 15000   // 300 us
)(
    input  wire clk,
    input  wire rst_n,
    input  wire [PIXELS*24-1:0] frame,
    output reg  pin
);
    localparam integer TOTAL = PIXELS * 24;
    localparam integer IDX_W = $clog2(TOTAL + 1);
    localparam integer CNT_W = (LATCH_CYCLES > BIT_CYCLES) ? $clog2(LATCH_CYCLES + 1)
                                                           : $clog2(BIT_CYCLES + 1);

    reg               active;
    reg [TOTAL-1:0]   shift;
    reg [IDX_W-1:0]   bit_index;
    reg [CNT_W-1:0]   count;

    // 发送顺序是"像素 0 先、每像素高位先"。frame 的低 24 位是像素 0，
    // 而左移寄存器先送出最高位，所以装帧时把像素顺序倒过来。
    // 用的是固定下标的连线重排，不产生逻辑。
    wire [TOTAL-1:0] load_vec;
    genvar p;
    generate
        for (p = 0; p < PIXELS; p = p + 1) begin : g_load
            assign load_vec[p*24 +: 24] = frame[(PIXELS-1-p)*24 +: 24];
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active <= 1'b0; shift <= {TOTAL{1'b0}};
            bit_index <= {IDX_W{1'b0}}; count <= {CNT_W{1'b0}}; pin <= 1'b0;
        end else if (!active) begin
            pin <= 1'b0;
            if (count == LATCH_CYCLES - 1) begin
                count <= {CNT_W{1'b0}};
                shift <= load_vec;
                bit_index <= {IDX_W{1'b0}};
                active <= 1'b1;
            end else count <= count + 1'b1;
        end else begin
            // 最高位先出
            pin <= (count < (shift[TOTAL-1] ? T1H_CYCLES : T0H_CYCLES));
            if (count == BIT_CYCLES - 1) begin
                count <= {CNT_W{1'b0}};
                shift <= shift << 1;
                if (bit_index == TOTAL - 1) active <= 1'b0;
                else bit_index <= bit_index + 1'b1;
            end else count <= count + 1'b1;
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (T0H_CYCLES >= BIT_CYCLES || T1H_CYCLES >= BIT_CYCLES)
            $fatal(1, "T0H/T1H must be shorter than BIT_CYCLES");
        if (PIXELS < 1)
            $fatal(1, "PIXELS must be at least 1");
    end
`endif
endmodule
