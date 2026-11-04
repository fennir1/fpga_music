`timescale 1ns/1ps
// ============================================================================
// bend_freq_word.v -- 给 32 位相位增量加一个弯音比例。
//
//   bent = base + (base * bend_q15) / 2^15
//        = base + ((base >> 8) * bend_q15) / 2^7
//
// bend_q15 是 Q15 有符号小数：0 不弯，+4014 约 +2 半音，-4014 约 -2 半音。
// 用 (base >> 8) 做乘法可以把操作数压到 25x16，Gowin 一个 DSP 就够，
// 截断误差小于 2^-24，听不出来。
//
// 输出寄存一拍。引擎每个采样帧都会重新锁存 freq_words（见
// shared_instrument_engine.v 的 snap_freq），所以按住音也能实时弯音。
// ============================================================================
module bend_freq_word (
    input  wire               clk,
    input  wire               rst_n,
    input  wire [31:0]        base_freq_word,
    input  wire signed [15:0] bend_q15,
    output reg  [31:0]        bent_freq_word
);
    // base < 2^31，右移 8 位后 < 2^23，25 位有符号足够。
    wire signed [24:0] base_hi = {1'b0, base_freq_word[31:8]};
    wire signed [40:0] delta   = base_hi * bend_q15;

    // base_hi 已经除以 256，还差 7 位才是 /2^15。
    wire signed [40:0] delta_q15 = delta >>> 7;
    wire signed [40:0] sum       = $signed({9'b0, base_freq_word}) + delta_q15;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) bent_freq_word <= 32'd0;
        else        bent_freq_word <= sum[31:0];
    end
endmodule


