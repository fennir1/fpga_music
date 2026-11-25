`timescale 1ns/1ps
// ============================================================================
// autoplay_note_map.v -- 绝对 MIDI 音高 -> (音名槽位, 八度档位)
//
// 音序器输出的是绝对音高；12 键接口只认“音名槽位”，LED 按槽位点灯，
// LCD 用八度提示人手换挡。两样东西都由这一块组合逻辑算出来，硬件里没有
// 除法器：
//
//     q      = floor(note / 12) = (note * 43) >> 9   // 对 0..127 精确
//     slot   = note - 12*q                           // 0..11，即音名
//     octave = q - BASE_NOTE/12                      // 相对 C4 的档位，-5..+5
//
// (note*43)>>9 的精确性在 sim/tb_note_map.v 里对 0..127 穷举验证。
// 12*q 用两次移位相加，避免综合出乘法器/除法器。
// ============================================================================
module autoplay_note_map #(
    parameter integer BASE_NOTE = 60
)(
    input  wire [6:0]        note,
    output wire [3:0]        slot,     // note % 12，0..11
    output wire signed [4:0] octave    // floor(note/12) - floor(BASE_NOTE/12)
);
    localparam integer BASE_Q = BASE_NOTE / 12;

    // note*43 = note<<5 + note<<3 + note<<1 + note，全部是移位加法，
    // 综合成几个 13 位加法器，不会推断出乘法器（当前时序本就吃紧）。
    // note 最大 127，127*43=5461，13 位足够；>>9 后是 floor(note/12)，0..10。
    wire [12:0] n5 = {6'd0, note} << 5;
    wire [12:0] n3 = {6'd0, note} << 3;
    wire [12:0] n1 = {6'd0, note} << 1;
    wire [12:0] prod = n5 + n3 + n1 + {6'd0, note};
    wire [3:0]  q    = prod[12:9];

    // 12*q = (q<<3) + (q<<2)
    wire [7:0]  twelve_q = {4'd0, q, 3'b000} + {4'd0, q, 2'b00};
    wire [7:0]  slot_full = {1'b0, note} - twelve_q;

    assign slot   = slot_full[3:0];
    assign octave = $signed({1'b0, q}) - BASE_Q;
endmodule

