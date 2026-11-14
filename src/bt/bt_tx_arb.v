`timescale 1ns/1ps
// ============================================================================
// bt_tx_arb.v -- 蓝牙串口发送仲裁
//
// 蓝牙这一路的 TX（AB22）上要跑两类东西：
//   源 0  协议应答（OK / PONG / DONE,n / KEYS / K / KO ...）—— 最高优先级
//   源 1  周期性状态行（STATE），可以等，最容易被挤掉 —— 低优先级
//
// 为什么要仲裁而不是直接接：
//   uart_tx 是「start 脉冲」接口，一次只发一个字节；两个源直接接会撞车。
//   这里把两个 valid/ready 流合成一路 start 脉冲。
//
// 防插队：
//   一条消息发到一半时（s0_busy 高但没有字节在手），绝不能切到源 1，
//   否则手机上会收到两条消息交织的乱码。所以 s0_busy 期间一律等。
//
// 注意：这和 USB 调试串口（U15）是两路独立的 uart_tx，互不影响 ——
//   调试线一直插着，蓝牙不能跟它抢。
// ============================================================================
module bt_tx_arb #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD   = 115200
)(
    input  wire       clk,
    input  wire       rst_n,

    // 源 0：协议应答（高优先级，整条消息期间 busy 持续为高）
    input  wire       s0_valid,
    input  wire [7:0] s0_data,
    input  wire       s0_busy,
    output reg        s0_ready,

    // 源 1：周期状态（低优先级，可以一直被挤）
    input  wire       s1_valid,
    input  wire [7:0] s1_data,
    input  wire       s1_busy,
    output reg        s1_ready,

    output wire       tx
);

    wire       tx_busy;
    reg        start;
    reg  [7:0] data;

    uart_tx #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (BAUD)
    ) u_tx (
        .clk   (clk),
        .rst_n (rst_n),
        .start (start),
        .data  (data),
        .tx    (tx),
        .busy  (tx_busy),
        .done  ()
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            start    <= 1'b0;
            data     <= 8'd0;
            s0_ready <= 1'b0;
            s1_ready <= 1'b0;
        end else begin
            start    <= 1'b0;
            s0_ready <= 1'b0;
            s1_ready <= 1'b0;

            // !start 是防止连发两拍：start 抬起的那一拍 uart_tx 还没置 busy
            if (!tx_busy && !start) begin
                if (s0_valid) begin
                    data     <= s0_data;
                    start    <= 1'b1;
                    s0_ready <= 1'b1;
                end else if (!s0_busy && s1_valid) begin
                    data     <= s1_data;
                    start    <= 1'b1;
                    s1_ready <= 1'b1;
                end
            end
        end
    end

endmodule
