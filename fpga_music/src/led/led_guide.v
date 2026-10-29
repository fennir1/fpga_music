`timescale 1ns/1ps
// ============================================================================
// led_guide.v -- 脱机演奏的 LED 曲目指引（12 键灯 + 板载状态灯）
//
// 像素分配（frame[n*24 +: 24]，GRB）：
//   n = 0        板载 WS2812（U15）：自动演奏时按拍闪，暂停时熄灭
//   n = 1..12    外接灯条 12 颗，对应 12 个触摸键（第 n-1 号键）
//
// 每个键的颜色优先级：
//   1. 手指按住（key_gate）      蓝，常亮 —— 表示"你现在弹的是这个键"
//   2. 音序器在响（seq_gate）    绿，亮度跟力度走 —— 表示"该按这个键"
//   3. 即将到来的音（next_key）  琥珀，越近越亮 —— 给反应时间
//   4. 其余                      灭
//
// 亮度上限：灯条 5 V 经 U42（MT9700，限流 0.45 A）供电，13 颗全白会到
// 780 mA，所以单通道上限压在 MAX_LEVEL=64（约 25%）。最坏情况 12 颗同时
// 点绿约 180 mA，加板载和余量仍在 0.45 A 内。
//
// 键序：灯条上第 n 颗对应键 n-1。若实物灯条排布不是从左到右，改 PIX_MAP。
// ============================================================================
module led_guide #(
    parameter integer PIXELS          = 13,
    parameter integer MAX_LEVEL       = 64,   // 单通道亮度上限（0.45 A 限制）
    parameter integer TOUCH_LEVEL     = 56,   // 手指按住时的蓝色亮度
    parameter integer LOOK_FAR_LEVEL  = 12,   // 下一个音还早
    parameter integer LOOK_NEAR_LEVEL = 32,   // 下一个音在 LOOK_NEAR_TICKS 内
    parameter integer LOOK_NEAR_TICKS = 12,   // 1/4 拍
    parameter integer BEAT_FLASH_TICKS = 6,   // 每拍开头亮几个 tick
    // 键 -> 灯条序号（0..11），每 4 位一个键，低位是键 0。
    // 默认就是键 0..11 依次对应灯条第 1..12 颗（灯条从靠近板子那头数起）。
    parameter [47:0]  PIX_MAP = 48'hB_A9_8765_4321_0
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        auto_play,
    input  wire [23:0] status_grb,     // 故障/初始化颜色，非 0 时压过拍灯
    input  wire [11:0] key_gate,
    input  wire [11:0] seq_gate,
    input  wire [83:0] seq_vels,
    input  wire [3:0]  next_key0,
    input  wire [3:0]  next_key1,
    input  wire [15:0] ticks_to_next,
    input  wire [5:0]  beat_pos,
    output wire [PIXELS*24-1:0] frame
);
    // ---- 板载状态灯 ----
    // 故障/初始化颜色优先，正常运行后板载灯改做拍灯（播放中）或暗绿（暂停）。
    wire flash = auto_play && (beat_pos < BEAT_FLASH_TICKS);
    wire [23:0] status_grb_out =
        (status_grb != 24'd0) ? status_grb :
        auto_play             ? (flash ? 24'hFF1000 : 24'h080800) :
                                24'h020200;

    // ---- 12 个键灯 ----
    wire [7:0] look_level = (ticks_to_next < LOOK_NEAR_TICKS) ?
                            LOOK_NEAR_LEVEL[7:0] : LOOK_FAR_LEVEL[7:0];

    genvar k;
    generate
        for (k = 0; k < 12; k = k + 1) begin : g_pix
            wire [6:0] vel7 = seq_vels[k*7 +: 7] >> 1;
            wire [7:0] green_level = (vel7 > MAX_LEVEL) ? MAX_LEVEL[7:0] : {1'b0, vel7};
            wire       is_touch = key_gate[k];
            wire       is_seq   = seq_gate[k];
            wire       is_next  = (next_key0 == k) || (next_key1 == k);

            // GRB：{G, R, B}
            wire [23:0] color =
                is_touch ? {8'd0, 8'd0, TOUCH_LEVEL[7:0]} :          // 蓝
                is_seq   ? {green_level, 8'd0, 8'd0} :               // 绿
                is_next  ? {(look_level >> 1), look_level, 8'd0} :   // 琥珀
                           24'h000000;

            // 键 k 对应的灯条像素号（+1 是因为像素 0 是板载那颗）
            localparam integer PIX = ((PIX_MAP >> (k*4)) & 48'hF) + 1;

            if (PIX < PIXELS)
                assign frame[PIX*24 +: 24] = color;
        end
    endgenerate

    assign frame[23:0] = status_grb_out;
endmodule
