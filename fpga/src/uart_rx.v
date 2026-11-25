`timescale 1ns/1ps
// ============================================================================
// uart_rx.v -- 8N1 串口接收器（蓝牙链路专用）
//
// 作用：把 HC-05 模块 TXD 引脚上的异步串行波形还原成一个字节流。
//
// 采样方式：
//   检测到起始位下降沿后，先等 DIV/2 个时钟，正好落在起始位中央；
//   之后每 DIV 个时钟采一次，于是每个数据位的采样点都在位中央，
//   对波特率误差的容忍度最大。
//
// 参数：
//   DIV  = CLK_HZ / BAUD。50 MHz / 115200 = 434，实际误差 0.006%，
//          远小于 UART 能容忍的 ±2%，所以不用做分数分频。
//
// 输出：
//   rx_valid / rx_data 同拍有效，只维持 1 个 clk。
//   本模块不开 FIFO —— 攒行是下游 bt_line_buf 的事。
// ============================================================================
module uart_rx #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD   = 115200
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx,        // 串口线，空闲时是高电平
    output reg        rx_valid,  // 收到一个完整字节
    output reg  [7:0] rx_data
);

    localparam integer DIV  = (CLK_HZ + BAUD / 2) / BAUD;
    localparam integer HALF = DIV / 2;

    // ------------------------------------------------------------------
    // 输入同步：rx 是异步信号，先过两级触发器消除亚稳态
    // ------------------------------------------------------------------
    reg rx_meta, rx_sync;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
        end else begin
            rx_meta <= rx;
            rx_sync <= rx_meta;
        end
    end

    // ------------------------------------------------------------------
    // 接收状态机
    //   bit_idx = 0        起始位中央，校验一下是不是假起始位（毛刺）
    //   bit_idx = 1..8     8 个数据位，LSB 先到
    //   bit_idx = 9        停止位，采完就把字节吐出去
    // ------------------------------------------------------------------
    reg [15:0] cnt;
    reg [3:0]  bit_idx;
    reg [7:0]  shift;
    reg        busy;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt      <= 16'd0;
            bit_idx  <= 4'd0;
            shift    <= 8'd0;
            busy     <= 1'b0;
            rx_valid <= 1'b0;
            rx_data  <= 8'd0;
        end else begin
            rx_valid <= 1'b0;                 // 默认拉低，只在出字节那拍抬高

            if (!busy) begin
                // 空闲时盯着下降沿；rx_sync 为低就是起始位来了
                if (!rx_sync) begin
                    busy    <= 1'b1;
                    cnt     <= HALF - 1;      // 半个位宽，挪到位中央
                    bit_idx <= 4'd0;
                end
            end else begin
                if (cnt == 16'd0) begin
                    cnt <= DIV - 1;           // 重新装载，准备下一位
                    if (bit_idx == 4'd0) begin
                        if (rx_sync) begin
                            busy <= 1'b0;     // 起始位中间是高电平 → 假起始位，放弃
                        end else begin
                            bit_idx <= 4'd1;
                        end
                    end else if (bit_idx <= 4'd8) begin
                        shift   <= {rx_sync, shift[7:1]};   // 低位先进
                        bit_idx <= bit_idx + 4'd1;
                    end else begin
                        rx_data  <= shift;
                        rx_valid <= 1'b1;     // 停止位采完，交出一个字节
                        busy     <= 1'b0;
                    end
                end else begin
                    cnt <= cnt - 16'd1;
                end
            end
        end
    end

endmodule
