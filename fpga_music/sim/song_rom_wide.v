`timescale 1ns/1ps
// ============================================================================
// song_rom_wide.v -- 只给 TB 用的合成曲库（不参与综合）
//
// 仿 tools/song2rom.py 生成的两个模块，但故意把音高撒到三个八度：
//   tick  48  C4 (60)  -> slot  0, octave  0
//   tick  96  E5 (76)  -> slot  4, octave +1
//   tick 144  A3 (57)  -> slot  9, octave -1
//   tick 192  B4 (71)  -> slot 11, octave  0
//   tick 240  C5 (72)  -> slot  0, octave +1
//   tick 288  A4 (69)  -> slot  9, octave  0
// 用来验证 note_map 的槽位/八度在真实走带里的行为，以及 LED 会按音名点亮。
// ============================================================================
module song_rom (
    input  wire        clk,
    input  wire [3:0]  song_sel,
    input  wire [7:0]  addr,
    output reg  [35:0] data
);
    localparam integer DEPTH = 1024;
    reg [35:0] mem [0:DEPTH-1];
    integer i;
    initial begin
        for (i = 0; i < DEPTH; i = i + 1) mem[i] = 36'hFFFFFFFFF;
        mem[0] = 36'h003030799;   // start= 48 dur=48 note=60 vel=25
        mem[1] = 36'h006030999;   // start= 96 dur=48 note=76 vel=25
        mem[2] = 36'h009030739;   // start=144 dur=48 note=57 vel=25
        mem[3] = 36'h00C0308F9;   // start=192 dur=48 note=71 vel=25
        mem[4] = 36'h00F030919;   // start=240 dur=48 note=72 vel=25
        mem[5] = 36'h0120308B9;   // start=288 dur=48 note=69 vel=25
    end
    always @(posedge clk) data <= mem[{song_sel[1:0], addr}];
endmodule

module song_info (
    input  wire [3:0]  song_sel,
    output wire [7:0]  events,
    output wire [15:0] frames_per_tick,
    output wire [15:0] length_ticks
);
    assign events          = (song_sel[1:0] == 2'd0) ? 8'd6 : 8'd0;
    assign frames_per_tick = 16'd500;
    assign length_ticks    = 16'd336;
endmodule
