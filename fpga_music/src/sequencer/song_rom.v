`timescale 1ns/1ps
// ============================================================================
// 本文件由 tools/song2rom.py 自动生成，请勿手改；改谱请改 songs/*.song。
// 事件字 36 位：[35:20] 起始 tick  [19:12] 时长 tick  [11:5] 音高  [4:0] 力度
// 1 tick = 1/48 拍；每首曲子占 256 个字，最多 4 首。
//
//   [0] 01_twinkle.song 小星星              42 事件, 2352 tick, 24.5 s, 120 BPM
//   [1] 02_frere_jacques.song 两只老虎             29 事件, 1392 tick, 14.5 s, 120 BPM
//   [2] 03_ode_to_joy.song 欢乐颂              30 事件, 1584 tick, 19.8 s, 100 BPM
//   [3] 04_fur_elise.song 致爱丽丝（主题）         41 事件,  816 tick, 10.6 s, 96 BPM
// ============================================================================
module song_rom (
    input  wire       clk,
    input  wire [3:0] song_sel,
    input  wire [7:0] addr,
    output reg  [35:0] data
);
    localparam integer DEPTH = 1024;
    reg [35:0] mem [0:DEPTH-1];
    integer i;
    initial begin
        for (i = 0; i < DEPTH; i = i + 1) mem[i] = 36'hFFFFFFFFF;  // 填充：起始 tick 0xFFFF
        // ---- [0] 小星星，42 个事件 ----
        mem[   0] = 36'h003030799;  // start=   48 dur= 48 note= 60 vel=25
        mem[   1] = 36'h006030799;  // start=   96 dur= 48 note= 60 vel=25
        mem[   2] = 36'h009030879;  // start=  144 dur= 48 note= 67 vel=25
        mem[   3] = 36'h00C030879;  // start=  192 dur= 48 note= 67 vel=25
        mem[   4] = 36'h00F0308B9;  // start=  240 dur= 48 note= 69 vel=25
        mem[   5] = 36'h0120308B9;  // start=  288 dur= 48 note= 69 vel=25
        mem[   6] = 36'h015060879;  // start=  336 dur= 96 note= 67 vel=25
        mem[   7] = 36'h01B030839;  // start=  432 dur= 48 note= 65 vel=25
        mem[   8] = 36'h01E030839;  // start=  480 dur= 48 note= 65 vel=25
        mem[   9] = 36'h021030819;  // start=  528 dur= 48 note= 64 vel=25
        mem[  10] = 36'h024030819;  // start=  576 dur= 48 note= 64 vel=25
        mem[  11] = 36'h0270307D9;  // start=  624 dur= 48 note= 62 vel=25
        mem[  12] = 36'h02A0307D9;  // start=  672 dur= 48 note= 62 vel=25
        mem[  13] = 36'h02D060799;  // start=  720 dur= 96 note= 60 vel=25
        mem[  14] = 36'h033030879;  // start=  816 dur= 48 note= 67 vel=25
        mem[  15] = 36'h036030879;  // start=  864 dur= 48 note= 67 vel=25
        mem[  16] = 36'h039030839;  // start=  912 dur= 48 note= 65 vel=25
        mem[  17] = 36'h03C030839;  // start=  960 dur= 48 note= 65 vel=25
        mem[  18] = 36'h03F030819;  // start= 1008 dur= 48 note= 64 vel=25
        mem[  19] = 36'h042030819;  // start= 1056 dur= 48 note= 64 vel=25
        mem[  20] = 36'h0450607D9;  // start= 1104 dur= 96 note= 62 vel=25
        mem[  21] = 36'h04B030879;  // start= 1200 dur= 48 note= 67 vel=25
        mem[  22] = 36'h04E030879;  // start= 1248 dur= 48 note= 67 vel=25
        mem[  23] = 36'h051030839;  // start= 1296 dur= 48 note= 65 vel=25
        mem[  24] = 36'h054030839;  // start= 1344 dur= 48 note= 65 vel=25
        mem[  25] = 36'h057030819;  // start= 1392 dur= 48 note= 64 vel=25
        mem[  26] = 36'h05A030819;  // start= 1440 dur= 48 note= 64 vel=25
        mem[  27] = 36'h05D0607D9;  // start= 1488 dur= 96 note= 62 vel=25
        mem[  28] = 36'h063030799;  // start= 1584 dur= 48 note= 60 vel=25
        mem[  29] = 36'h066030799;  // start= 1632 dur= 48 note= 60 vel=25
        mem[  30] = 36'h069030879;  // start= 1680 dur= 48 note= 67 vel=25
        mem[  31] = 36'h06C030879;  // start= 1728 dur= 48 note= 67 vel=25
        mem[  32] = 36'h06F0308B9;  // start= 1776 dur= 48 note= 69 vel=25
        mem[  33] = 36'h0720308B9;  // start= 1824 dur= 48 note= 69 vel=25
        mem[  34] = 36'h075060879;  // start= 1872 dur= 96 note= 67 vel=25
        mem[  35] = 36'h07B030839;  // start= 1968 dur= 48 note= 65 vel=25
        mem[  36] = 36'h07E030839;  // start= 2016 dur= 48 note= 65 vel=25
        mem[  37] = 36'h081030819;  // start= 2064 dur= 48 note= 64 vel=25
        mem[  38] = 36'h084030819;  // start= 2112 dur= 48 note= 64 vel=25
        mem[  39] = 36'h0870307D9;  // start= 2160 dur= 48 note= 62 vel=25
        mem[  40] = 36'h08A0307D9;  // start= 2208 dur= 48 note= 62 vel=25
        mem[  41] = 36'h08D060799;  // start= 2256 dur= 96 note= 60 vel=25
        // ---- [1] 两只老虎，29 个事件 ----
        mem[ 256] = 36'h003030799;  // start=   48 dur= 48 note= 60 vel=25
        mem[ 257] = 36'h0060307D9;  // start=   96 dur= 48 note= 62 vel=25
        mem[ 258] = 36'h009030819;  // start=  144 dur= 48 note= 64 vel=25
        mem[ 259] = 36'h00C030799;  // start=  192 dur= 48 note= 60 vel=25
        mem[ 260] = 36'h00F030799;  // start=  240 dur= 48 note= 60 vel=25
        mem[ 261] = 36'h0120307D9;  // start=  288 dur= 48 note= 62 vel=25
        mem[ 262] = 36'h015030819;  // start=  336 dur= 48 note= 64 vel=25
        mem[ 263] = 36'h018030799;  // start=  384 dur= 48 note= 60 vel=25
        mem[ 264] = 36'h01B030819;  // start=  432 dur= 48 note= 64 vel=25
        mem[ 265] = 36'h01E030839;  // start=  480 dur= 48 note= 65 vel=25
        mem[ 266] = 36'h021060879;  // start=  528 dur= 96 note= 67 vel=25
        mem[ 267] = 36'h027030819;  // start=  624 dur= 48 note= 64 vel=25
        mem[ 268] = 36'h02A030839;  // start=  672 dur= 48 note= 65 vel=25
        mem[ 269] = 36'h02D060879;  // start=  720 dur= 96 note= 67 vel=25
        mem[ 270] = 36'h033018879;  // start=  816 dur= 24 note= 67 vel=25
        mem[ 271] = 36'h0348188B9;  // start=  840 dur= 24 note= 69 vel=25
        mem[ 272] = 36'h036018879;  // start=  864 dur= 24 note= 67 vel=25
        mem[ 273] = 36'h037818839;  // start=  888 dur= 24 note= 65 vel=25
        mem[ 274] = 36'h039030819;  // start=  912 dur= 48 note= 64 vel=25
        mem[ 275] = 36'h03C030799;  // start=  960 dur= 48 note= 60 vel=25
        mem[ 276] = 36'h03F018879;  // start= 1008 dur= 24 note= 67 vel=25
        mem[ 277] = 36'h0408188B9;  // start= 1032 dur= 24 note= 69 vel=25
        mem[ 278] = 36'h042018879;  // start= 1056 dur= 24 note= 67 vel=25
        mem[ 279] = 36'h043818839;  // start= 1080 dur= 24 note= 65 vel=25
        mem[ 280] = 36'h045030819;  // start= 1104 dur= 48 note= 64 vel=25
        mem[ 281] = 36'h048030799;  // start= 1152 dur= 48 note= 60 vel=25
        mem[ 282] = 36'h04B030799;  // start= 1200 dur= 48 note= 60 vel=25
        mem[ 283] = 36'h04E030879;  // start= 1248 dur= 48 note= 67 vel=25
        mem[ 284] = 36'h051060799;  // start= 1296 dur= 96 note= 60 vel=25
        // ---- [2] 欢乐颂，30 个事件 ----
        mem[ 512] = 36'h003030819;  // start=   48 dur= 48 note= 64 vel=25
        mem[ 513] = 36'h006030819;  // start=   96 dur= 48 note= 64 vel=25
        mem[ 514] = 36'h009030839;  // start=  144 dur= 48 note= 65 vel=25
        mem[ 515] = 36'h00C030879;  // start=  192 dur= 48 note= 67 vel=25
        mem[ 516] = 36'h00F030879;  // start=  240 dur= 48 note= 67 vel=25
        mem[ 517] = 36'h012030839;  // start=  288 dur= 48 note= 65 vel=25
        mem[ 518] = 36'h015030819;  // start=  336 dur= 48 note= 64 vel=25
        mem[ 519] = 36'h0180307D9;  // start=  384 dur= 48 note= 62 vel=25
        mem[ 520] = 36'h01B030799;  // start=  432 dur= 48 note= 60 vel=25
        mem[ 521] = 36'h01E030799;  // start=  480 dur= 48 note= 60 vel=25
        mem[ 522] = 36'h0210307D9;  // start=  528 dur= 48 note= 62 vel=25
        mem[ 523] = 36'h024030819;  // start=  576 dur= 48 note= 64 vel=25
        mem[ 524] = 36'h027048819;  // start=  624 dur= 72 note= 64 vel=25
        mem[ 525] = 36'h02B8187D9;  // start=  696 dur= 24 note= 62 vel=25
        mem[ 526] = 36'h02D0607D9;  // start=  720 dur= 96 note= 62 vel=25
        mem[ 527] = 36'h033030819;  // start=  816 dur= 48 note= 64 vel=25
        mem[ 528] = 36'h036030819;  // start=  864 dur= 48 note= 64 vel=25
        mem[ 529] = 36'h039030839;  // start=  912 dur= 48 note= 65 vel=25
        mem[ 530] = 36'h03C030879;  // start=  960 dur= 48 note= 67 vel=25
        mem[ 531] = 36'h03F030879;  // start= 1008 dur= 48 note= 67 vel=25
        mem[ 532] = 36'h042030839;  // start= 1056 dur= 48 note= 65 vel=25
        mem[ 533] = 36'h045030819;  // start= 1104 dur= 48 note= 64 vel=25
        mem[ 534] = 36'h0480307D9;  // start= 1152 dur= 48 note= 62 vel=25
        mem[ 535] = 36'h04B030799;  // start= 1200 dur= 48 note= 60 vel=25
        mem[ 536] = 36'h04E030799;  // start= 1248 dur= 48 note= 60 vel=25
        mem[ 537] = 36'h0510307D9;  // start= 1296 dur= 48 note= 62 vel=25
        mem[ 538] = 36'h054030819;  // start= 1344 dur= 48 note= 64 vel=25
        mem[ 539] = 36'h0570487D9;  // start= 1392 dur= 72 note= 62 vel=25
        mem[ 540] = 36'h05B818799;  // start= 1464 dur= 24 note= 60 vel=25
        mem[ 541] = 36'h05D060799;  // start= 1488 dur= 96 note= 60 vel=25
        // ---- [3] 致爱丽丝（主题），41 个事件 ----
        mem[ 768] = 36'h00300C8F9;  // start=   48 dur= 12 note= 71 vel=25
        mem[ 769] = 36'h003C0C8D9;  // start=   60 dur= 12 note= 70 vel=25
        mem[ 770] = 36'h00480C8F9;  // start=   72 dur= 12 note= 71 vel=25
        mem[ 771] = 36'h00540C8D9;  // start=   84 dur= 12 note= 70 vel=25
        mem[ 772] = 36'h00600C8F9;  // start=   96 dur= 12 note= 71 vel=25
        mem[ 773] = 36'h006C0C859;  // start=  108 dur= 12 note= 66 vel=25
        mem[ 774] = 36'h00780C8B9;  // start=  120 dur= 12 note= 69 vel=25
        mem[ 775] = 36'h00840C879;  // start=  132 dur= 12 note= 67 vel=25
        mem[ 776] = 36'h009030819;  // start=  144 dur= 48 note= 64 vel=25
        mem[ 777] = 36'h00C00C799;  // start=  192 dur= 12 note= 60 vel=25
        mem[ 778] = 36'h00CC0C819;  // start=  204 dur= 12 note= 64 vel=25
        mem[ 779] = 36'h00D80C8B9;  // start=  216 dur= 12 note= 69 vel=25
        mem[ 780] = 36'h00E4248F9;  // start=  228 dur= 36 note= 71 vel=25
        mem[ 781] = 36'h01080C819;  // start=  264 dur= 12 note= 64 vel=25
        mem[ 782] = 36'h01140C899;  // start=  276 dur= 12 note= 68 vel=25
        mem[ 783] = 36'h0120308F9;  // start=  288 dur= 48 note= 71 vel=25
        mem[ 784] = 36'h01500C8F9;  // start=  336 dur= 12 note= 71 vel=25
        mem[ 785] = 36'h015C0C8D9;  // start=  348 dur= 12 note= 70 vel=25
        mem[ 786] = 36'h01680C8F9;  // start=  360 dur= 12 note= 71 vel=25
        mem[ 787] = 36'h01740C8D9;  // start=  372 dur= 12 note= 70 vel=25
        mem[ 788] = 36'h01800C8F9;  // start=  384 dur= 12 note= 71 vel=25
        mem[ 789] = 36'h018C0C859;  // start=  396 dur= 12 note= 66 vel=25
        mem[ 790] = 36'h01980C8B9;  // start=  408 dur= 12 note= 69 vel=25
        mem[ 791] = 36'h01A40C879;  // start=  420 dur= 12 note= 67 vel=25
        mem[ 792] = 36'h01B030819;  // start=  432 dur= 48 note= 64 vel=25
        mem[ 793] = 36'h01E00C799;  // start=  480 dur= 12 note= 60 vel=25
        mem[ 794] = 36'h01EC0C819;  // start=  492 dur= 12 note= 64 vel=25
        mem[ 795] = 36'h01F80C8B9;  // start=  504 dur= 12 note= 69 vel=25
        mem[ 796] = 36'h0204248F9;  // start=  516 dur= 36 note= 71 vel=25
        mem[ 797] = 36'h02280C819;  // start=  552 dur= 12 note= 64 vel=25
        mem[ 798] = 36'h02340C8F9;  // start=  564 dur= 12 note= 71 vel=25
        mem[ 799] = 36'h0240308B9;  // start=  576 dur= 48 note= 69 vel=25
        mem[ 800] = 36'h02700C8F9;  // start=  624 dur= 12 note= 71 vel=25
        mem[ 801] = 36'h027C0C8D9;  // start=  636 dur= 12 note= 70 vel=25
        mem[ 802] = 36'h02880C8F9;  // start=  648 dur= 12 note= 71 vel=25
        mem[ 803] = 36'h02940C8D9;  // start=  660 dur= 12 note= 70 vel=25
        mem[ 804] = 36'h02A00C8F9;  // start=  672 dur= 12 note= 71 vel=25
        mem[ 805] = 36'h02AC0C859;  // start=  684 dur= 12 note= 66 vel=25
        mem[ 806] = 36'h02B80C8B9;  // start=  696 dur= 12 note= 69 vel=25
        mem[ 807] = 36'h02C40C879;  // start=  708 dur= 12 note= 67 vel=25
        mem[ 808] = 36'h02D060819;  // start=  720 dur= 96 note= 64 vel=25
    end
    always @(posedge clk) data <= mem[{song_sel[1:0], addr}];
endmodule

// ----------------------------------------------------------------------------
// 每首曲子的头部信息。song_sel 越界时按第 0 首处理，事件数为 0 表示无曲。
// ----------------------------------------------------------------------------
module song_info (
    input  wire [3:0]  song_sel,
    output reg  [7:0]  events,
    output reg  [15:0] frames_per_tick,
    output reg  [15:0] length_ticks
);
    always @* begin
        case (song_sel[1:0])
            2'd0: begin events = 8'd 42; frames_per_tick = 16'd  500; length_ticks = 16'd 2352; end
            2'd1: begin events = 8'd 29; frames_per_tick = 16'd  500; length_ticks = 16'd 1392; end
            2'd2: begin events = 8'd 30; frames_per_tick = 16'd  600; length_ticks = 16'd 1584; end
            2'd3: begin events = 8'd 41; frames_per_tick = 16'd  625; length_ticks = 16'd  816; end
            default: begin events = 8'd0; frames_per_tick = 16'd500; length_ticks = 16'd0; end
        endcase
    end
endmodule
