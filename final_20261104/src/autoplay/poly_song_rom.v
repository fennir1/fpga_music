`timescale 1ns/1ps
// ============================================================================
// 本文件由 tools/polyjson2rom.py 自动生成，请勿手改。
// 改谱请改 fpga_music/songs/poly/*.json 后重跑：py tools/polyjson2rom.py
//
// 事件字 48 位：[47:32] 起始 tick  [31:24] 时长  [23:17] 音高  [16:10] 力度
//               [9:6] 槽位  [5:2] 音名（midi 对 12 取余）  [1:0] 保留
// 槽位由生成器离线分配，保证同时发声的音不在同一个槽；跨八度同音名可同时响。
// ============================================================================
//   [0] turkish_march.json 120 事件  1920 tick   20.0 s  120 BPM
//        最多 4 个同时按住，同 tick 最多 4 个起音，用到槽 0,1,2,3
//        来源 https://www.mutopiaproject.org/ftp/MozartWA/KV331/KV331_3_RondoAllaTurca/
//   [1] exodus.json    180 事件  2304 tick   30.0 s  96 BPM
//        最多 5 个同时按住，同 tick 最多 5 个起音，用到槽 0,1,2,3,4
//        来源 https://www.everyonepiano.cn/Music-9408.html
// ============================================================================
module poly_song_rom (
    input  wire       clk,
    input  wire [1:0] song_sel,
    input  wire [7:0] addr,
    output reg  [47:0] data
);
    localparam integer DEPTH = 512;
    reg [47:0] mem [0:DEPTH-1];
    integer i;
    initial begin
        for (i = 0; i < DEPTH; i = i + 1) mem[i] = 48'hFFFFFFFFFFFF;
        // ---- [0] 土耳其进行曲：开头双手选段，120 个事件 ----
        mem[   0] = 48'h0000188F682C;  // start=   0 dur= 24 midi= 71 vel= 90 slot= 0 pc=11
        mem[   1] = 48'h0018188B6824;  // start=  24 dur= 24 midi= 69 vel= 90 slot= 0 pc= 9
        mem[   2] = 48'h003018896820;  // start=  48 dur= 24 midi= 68 vel= 90 slot= 0 pc= 8
        mem[   3] = 48'h0048188B6824;  // start=  72 dur= 24 midi= 69 vel= 90 slot= 0 pc= 9
        mem[   4] = 48'h006030736824;  // start=  96 dur= 48 midi= 57 vel= 90 slot= 0 pc= 9
        mem[   5] = 48'h006030916840;  // start=  96 dur= 48 midi= 72 vel= 90 slot= 1 pc= 0
        mem[   6] = 48'h009030796800;  // start= 144 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[   7] = 48'h009030816850;  // start= 144 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[   8] = 48'h00C030796800;  // start= 192 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[   9] = 48'h00C030816850;  // start= 192 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  10] = 48'h00C018956888;  // start= 192 dur= 24 midi= 74 vel= 90 slot= 2 pc= 2
        mem[  11] = 48'h00D818916880;  // start= 216 dur= 24 midi= 72 vel= 90 slot= 2 pc= 0
        mem[  12] = 48'h00F030796800;  // start= 240 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[  13] = 48'h00F030816850;  // start= 240 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  14] = 48'h00F0188F68AC;  // start= 240 dur= 24 midi= 71 vel= 90 slot= 2 pc=11
        mem[  15] = 48'h010818916880;  // start= 264 dur= 24 midi= 72 vel= 90 slot= 2 pc= 0
        mem[  16] = 48'h012030736824;  // start= 288 dur= 48 midi= 57 vel= 90 slot= 0 pc= 9
        mem[  17] = 48'h012030996850;  // start= 288 dur= 48 midi= 76 vel= 90 slot= 1 pc= 4
        mem[  18] = 48'h015030796800;  // start= 336 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[  19] = 48'h015030816850;  // start= 336 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  20] = 48'h018030796800;  // start= 384 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[  21] = 48'h018030816850;  // start= 384 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  22] = 48'h0180189B6894;  // start= 384 dur= 24 midi= 77 vel= 90 slot= 2 pc= 5
        mem[  23] = 48'h019818996890;  // start= 408 dur= 24 midi= 76 vel= 90 slot= 2 pc= 4
        mem[  24] = 48'h01B030796800;  // start= 432 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[  25] = 48'h01B030816850;  // start= 432 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  26] = 48'h01B01897688C;  // start= 432 dur= 24 midi= 75 vel= 90 slot= 2 pc= 3
        mem[  27] = 48'h01C818996890;  // start= 456 dur= 24 midi= 76 vel= 90 slot= 2 pc= 4
        mem[  28] = 48'h01E030736824;  // start= 480 dur= 48 midi= 57 vel= 90 slot= 0 pc= 9
        mem[  29] = 48'h01E018A7686C;  // start= 480 dur= 24 midi= 83 vel= 90 slot= 1 pc=11
        mem[  30] = 48'h01F818A36864;  // start= 504 dur= 24 midi= 81 vel= 90 slot= 1 pc= 9
        mem[  31] = 48'h021030796800;  // start= 528 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[  32] = 48'h021030816850;  // start= 528 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  33] = 48'h021018A168A0;  // start= 528 dur= 24 midi= 80 vel= 90 slot= 2 pc= 8
        mem[  34] = 48'h022818A368A4;  // start= 552 dur= 24 midi= 81 vel= 90 slot= 2 pc= 9
        mem[  35] = 48'h024030736824;  // start= 576 dur= 48 midi= 57 vel= 90 slot= 0 pc= 9
        mem[  36] = 48'h024018A7686C;  // start= 576 dur= 24 midi= 83 vel= 90 slot= 1 pc=11
        mem[  37] = 48'h025818A36864;  // start= 600 dur= 24 midi= 81 vel= 90 slot= 1 pc= 9
        mem[  38] = 48'h027030796800;  // start= 624 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[  39] = 48'h027030816850;  // start= 624 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  40] = 48'h027018A168A0;  // start= 624 dur= 24 midi= 80 vel= 90 slot= 2 pc= 8
        mem[  41] = 48'h028818A368A4;  // start= 648 dur= 24 midi= 81 vel= 90 slot= 2 pc= 9
        mem[  42] = 48'h02A030736824;  // start= 672 dur= 48 midi= 57 vel= 90 slot= 0 pc= 9
        mem[  43] = 48'h02A060A96840;  // start= 672 dur= 96 midi= 84 vel= 90 slot= 1 pc= 0
        mem[  44] = 48'h02D030796800;  // start= 720 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[  45] = 48'h02D030816890;  // start= 720 dur= 48 midi= 64 vel= 90 slot= 2 pc= 4
        mem[  46] = 48'h030030796800;  // start= 768 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[  47] = 48'h030030816850;  // start= 768 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  48] = 48'h030030A368A4;  // start= 768 dur= 48 midi= 81 vel= 90 slot= 2 pc= 9
        mem[  49] = 48'h033030796800;  // start= 816 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[  50] = 48'h033030816850;  // start= 816 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  51] = 48'h03302AA96880;  // start= 816 dur= 42 midi= 84 vel= 90 slot= 2 pc= 0
        mem[  52] = 48'h035A039F689C;  // start= 858 dur=  3 midi= 79 vel= 90 slot= 2 pc= 7
        mem[  53] = 48'h035D03A368A4;  // start= 861 dur=  3 midi= 81 vel= 90 slot= 2 pc= 9
        mem[  54] = 48'h036030696810;  // start= 864 dur= 48 midi= 52 vel= 90 slot= 0 pc= 4
        mem[  55] = 48'h036030A7686C;  // start= 864 dur= 48 midi= 83 vel= 90 slot= 1 pc=11
        mem[  56] = 48'h03903077682C;  // start= 912 dur= 48 midi= 59 vel= 90 slot= 0 pc=11
        mem[  57] = 48'h039030816850;  // start= 912 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  58] = 48'h0390309D6898;  // start= 912 dur= 48 midi= 78 vel= 90 slot= 2 pc= 6
        mem[  59] = 48'h039030A368E4;  // start= 912 dur= 48 midi= 81 vel= 90 slot= 3 pc= 9
        mem[  60] = 48'h03C03077682C;  // start= 960 dur= 48 midi= 59 vel= 90 slot= 0 pc=11
        mem[  61] = 48'h03C030816850;  // start= 960 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  62] = 48'h03C030996890;  // start= 960 dur= 48 midi= 76 vel= 90 slot= 2 pc= 4
        mem[  63] = 48'h03C0309F68DC;  // start= 960 dur= 48 midi= 79 vel= 90 slot= 3 pc= 7
        mem[  64] = 48'h03F03077682C;  // start=1008 dur= 48 midi= 59 vel= 90 slot= 0 pc=11
        mem[  65] = 48'h03F030816850;  // start=1008 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  66] = 48'h03F02A9D6898;  // start=1008 dur= 42 midi= 78 vel= 90 slot= 2 pc= 6
        mem[  67] = 48'h03F02AA368E4;  // start=1008 dur= 42 midi= 81 vel= 90 slot= 3 pc= 9
        mem[  68] = 48'h041A039F689C;  // start=1050 dur=  3 midi= 79 vel= 90 slot= 2 pc= 7
        mem[  69] = 48'h041D03A368A4;  // start=1053 dur=  3 midi= 81 vel= 90 slot= 2 pc= 9
        mem[  70] = 48'h042030696810;  // start=1056 dur= 48 midi= 52 vel= 90 slot= 0 pc= 4
        mem[  71] = 48'h042030A7686C;  // start=1056 dur= 48 midi= 83 vel= 90 slot= 1 pc=11
        mem[  72] = 48'h04503077682C;  // start=1104 dur= 48 midi= 59 vel= 90 slot= 0 pc=11
        mem[  73] = 48'h045030816850;  // start=1104 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  74] = 48'h0450309D6898;  // start=1104 dur= 48 midi= 78 vel= 90 slot= 2 pc= 6
        mem[  75] = 48'h045030A368E4;  // start=1104 dur= 48 midi= 81 vel= 90 slot= 3 pc= 9
        mem[  76] = 48'h04803077682C;  // start=1152 dur= 48 midi= 59 vel= 90 slot= 0 pc=11
        mem[  77] = 48'h048030816850;  // start=1152 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  78] = 48'h048030996890;  // start=1152 dur= 48 midi= 76 vel= 90 slot= 2 pc= 4
        mem[  79] = 48'h0480309F68DC;  // start=1152 dur= 48 midi= 79 vel= 90 slot= 3 pc= 7
        mem[  80] = 48'h04B03077682C;  // start=1200 dur= 48 midi= 59 vel= 90 slot= 0 pc=11
        mem[  81] = 48'h04B030816850;  // start=1200 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  82] = 48'h04B02A9D6898;  // start=1200 dur= 42 midi= 78 vel= 90 slot= 2 pc= 6
        mem[  83] = 48'h04B02AA368E4;  // start=1200 dur= 42 midi= 81 vel= 90 slot= 3 pc= 9
        mem[  84] = 48'h04DA039F689C;  // start=1242 dur=  3 midi= 79 vel= 90 slot= 2 pc= 7
        mem[  85] = 48'h04DD03A368A4;  // start=1245 dur=  3 midi= 81 vel= 90 slot= 2 pc= 9
        mem[  86] = 48'h04E030696810;  // start=1248 dur= 48 midi= 52 vel= 90 slot= 0 pc= 4
        mem[  87] = 48'h04E030A7686C;  // start=1248 dur= 48 midi= 83 vel= 90 slot= 1 pc=11
        mem[  88] = 48'h05103077682C;  // start=1296 dur= 48 midi= 59 vel= 90 slot= 0 pc=11
        mem[  89] = 48'h051030816850;  // start=1296 dur= 48 midi= 64 vel= 90 slot= 1 pc= 4
        mem[  90] = 48'h0510309D6898;  // start=1296 dur= 48 midi= 78 vel= 90 slot= 2 pc= 6
        mem[  91] = 48'h051030A368E4;  // start=1296 dur= 48 midi= 81 vel= 90 slot= 3 pc= 9
        mem[  92] = 48'h0540305F682C;  // start=1344 dur= 48 midi= 47 vel= 90 slot= 0 pc=11
        mem[  93] = 48'h054030996850;  // start=1344 dur= 48 midi= 76 vel= 90 slot= 1 pc= 4
        mem[  94] = 48'h0540309F689C;  // start=1344 dur= 48 midi= 79 vel= 90 slot= 2 pc= 7
        mem[  95] = 48'h05703077682C;  // start=1392 dur= 48 midi= 59 vel= 90 slot= 0 pc=11
        mem[  96] = 48'h05703097684C;  // start=1392 dur= 48 midi= 75 vel= 90 slot= 1 pc= 3
        mem[  97] = 48'h0570309D6898;  // start=1392 dur= 48 midi= 78 vel= 90 slot= 2 pc= 6
        mem[  98] = 48'h05A060696810;  // start=1440 dur= 96 midi= 52 vel= 90 slot= 0 pc= 4
        mem[  99] = 48'h05A060996850;  // start=1440 dur= 96 midi= 76 vel= 90 slot= 1 pc= 4
        mem[ 100] = 48'h060030916800;  // start=1536 dur= 48 midi= 72 vel= 90 slot= 0 pc= 0
        mem[ 101] = 48'h060030996850;  // start=1536 dur= 48 midi= 76 vel= 90 slot= 1 pc= 4
        mem[ 102] = 48'h063030956808;  // start=1584 dur= 48 midi= 74 vel= 90 slot= 0 pc= 2
        mem[ 103] = 48'h0630309B6854;  // start=1584 dur= 48 midi= 77 vel= 90 slot= 1 pc= 5
        mem[ 104] = 48'h066030616800;  // start=1632 dur= 48 midi= 48 vel= 90 slot= 0 pc= 0
        mem[ 105] = 48'h066030996850;  // start=1632 dur= 48 midi= 76 vel= 90 slot= 1 pc= 4
        mem[ 106] = 48'h0660309F689C;  // start=1632 dur= 48 midi= 79 vel= 90 slot= 2 pc= 7
        mem[ 107] = 48'h069030796800;  // start=1680 dur= 48 midi= 60 vel= 90 slot= 0 pc= 0
        mem[ 108] = 48'h069030996850;  // start=1680 dur= 48 midi= 76 vel= 90 slot= 1 pc= 4
        mem[ 109] = 48'h0690309F689C;  // start=1680 dur= 48 midi= 79 vel= 90 slot= 2 pc= 7
        mem[ 110] = 48'h06C030696810;  // start=1728 dur= 48 midi= 52 vel= 90 slot= 0 pc= 4
        mem[ 111] = 48'h06C018A36864;  // start=1728 dur= 24 midi= 81 vel= 90 slot= 1 pc= 9
        mem[ 112] = 48'h06D8189F685C;  // start=1752 dur= 24 midi= 79 vel= 90 slot= 1 pc= 7
        mem[ 113] = 48'h06F030816810;  // start=1776 dur= 48 midi= 64 vel= 90 slot= 0 pc= 4
        mem[ 114] = 48'h06F0189B6854;  // start=1776 dur= 24 midi= 77 vel= 90 slot= 1 pc= 5
        mem[ 115] = 48'h070818996850;  // start=1800 dur= 24 midi= 76 vel= 90 slot= 1 pc= 4
        mem[ 116] = 48'h0720606F681C;  // start=1824 dur= 96 midi= 55 vel= 90 slot= 0 pc= 7
        mem[ 117] = 48'h0720308F686C;  // start=1824 dur= 48 midi= 71 vel= 90 slot= 1 pc=11
        mem[ 118] = 48'h072060956888;  // start=1824 dur= 96 midi= 74 vel= 90 slot= 2 pc= 2
        mem[ 119] = 48'h07503087685C;  // start=1872 dur= 48 midi= 67 vel= 90 slot= 1 pc= 7
        // ---- [1] 出埃及记：la-re-la-sol起点主体选段，180 个事件 ----
        mem[ 256] = 48'h0000304D2008;  // start=   0 dur= 48 midi= 38 vel= 72 slot= 0 pc= 2
        mem[ 257] = 48'h000030652048;  // start=   0 dur= 48 midi= 50 vel= 72 slot= 1 pc= 2
        mem[ 258] = 48'h0000308BA4A4;  // start=   0 dur= 48 midi= 69 vel=105 slot= 2 pc= 9
        mem[ 259] = 48'h000030A3A4E4;  // start=   0 dur= 48 midi= 81 vel=105 slot= 3 pc= 9
        mem[ 260] = 48'h0030164D2408;  // start=  48 dur= 22 midi= 38 vel= 73 slot= 0 pc= 2
        mem[ 261] = 48'h0030907DA448;  // start=  48 dur=144 midi= 62 vel=105 slot= 1 pc= 2
        mem[ 262] = 48'h00309083A494;  // start=  48 dur=144 midi= 65 vel=105 slot= 2 pc= 5
        mem[ 263] = 48'h0030908BA4E4;  // start=  48 dur=144 midi= 69 vel=105 slot= 3 pc= 9
        mem[ 264] = 48'h00309095A508;  // start=  48 dur=144 midi= 74 vel=105 slot= 4 pc= 2
        mem[ 265] = 48'h004816652408;  // start=  72 dur= 22 midi= 50 vel= 73 slot= 0 pc= 2
        mem[ 266] = 48'h0060166B2414;  // start=  96 dur= 22 midi= 53 vel= 73 slot= 0 pc= 5
        mem[ 267] = 48'h007816732424;  // start= 120 dur= 22 midi= 57 vel= 73 slot= 0 pc= 9
        mem[ 268] = 48'h0090167D2408;  // start= 144 dur= 22 midi= 62 vel= 73 slot= 0 pc= 2
        mem[ 269] = 48'h00A816732424;  // start= 168 dur= 22 midi= 57 vel= 73 slot= 0 pc= 9
        mem[ 270] = 48'h00C0166B1814;  // start= 192 dur= 22 midi= 53 vel= 70 slot= 0 pc= 5
        mem[ 271] = 48'h00C0308BA464;  // start= 192 dur= 48 midi= 69 vel=105 slot= 1 pc= 9
        mem[ 272] = 48'h00C030A3A4A4;  // start= 192 dur= 48 midi= 81 vel=105 slot= 2 pc= 9
        mem[ 273] = 48'h00D816651808;  // start= 216 dur= 22 midi= 50 vel= 70 slot= 0 pc= 2
        mem[ 274] = 48'h00F01657301C;  // start= 240 dur= 22 midi= 43 vel= 76 slot= 0 pc= 7
        mem[ 275] = 48'h00F09087A45C;  // start= 240 dur=144 midi= 67 vel=105 slot= 1 pc= 7
        mem[ 276] = 48'h00F0908FA4AC;  // start= 240 dur=144 midi= 71 vel=105 slot= 2 pc=11
        mem[ 277] = 48'h00F09095A4C8;  // start= 240 dur=144 midi= 74 vel=105 slot= 3 pc= 2
        mem[ 278] = 48'h00F0909FA51C;  // start= 240 dur=144 midi= 79 vel=105 slot= 4 pc= 7
        mem[ 279] = 48'h0108166F181C;  // start= 264 dur= 22 midi= 55 vel= 70 slot= 0 pc= 7
        mem[ 280] = 48'h01201677182C;  // start= 288 dur= 22 midi= 59 vel= 70 slot= 0 pc=11
        mem[ 281] = 48'h0138167D1808;  // start= 312 dur= 22 midi= 62 vel= 70 slot= 0 pc= 2
        mem[ 282] = 48'h01501687181C;  // start= 336 dur= 22 midi= 67 vel= 70 slot= 0 pc= 7
        mem[ 283] = 48'h0168167D1808;  // start= 360 dur= 22 midi= 62 vel= 70 slot= 0 pc= 2
        mem[ 284] = 48'h01801677182C;  // start= 384 dur= 22 midi= 59 vel= 70 slot= 0 pc=11
        mem[ 285] = 48'h0180307DA448;  // start= 384 dur= 48 midi= 62 vel=105 slot= 1 pc= 2
        mem[ 286] = 48'h01803095A488;  // start= 384 dur= 48 midi= 74 vel=105 slot= 2 pc= 2
        mem[ 287] = 48'h019816731824;  // start= 408 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 288] = 48'h01B016493000;  // start= 432 dur= 22 midi= 36 vel= 76 slot= 0 pc= 0
        mem[ 289] = 48'h01B03083A454;  // start= 432 dur= 48 midi= 65 vel=105 slot= 1 pc= 5
        mem[ 290] = 48'h01B0308BA4A4;  // start= 432 dur= 48 midi= 69 vel=105 slot= 2 pc= 9
        mem[ 291] = 48'h01B03091A4C0;  // start= 432 dur= 48 midi= 72 vel=105 slot= 3 pc= 0
        mem[ 292] = 48'h01B0309BA514;  // start= 432 dur= 48 midi= 77 vel=105 slot= 4 pc= 5
        mem[ 293] = 48'h01C81657181C;  // start= 456 dur= 22 midi= 43 vel= 70 slot= 0 pc= 7
        mem[ 294] = 48'h01E016611800;  // start= 480 dur= 22 midi= 48 vel= 70 slot= 0 pc= 0
        mem[ 295] = 48'h01E03087A45C;  // start= 480 dur= 48 midi= 67 vel=105 slot= 1 pc= 7
        mem[ 296] = 48'h01E0309FA49C;  // start= 480 dur= 48 midi= 79 vel=105 slot= 2 pc= 7
        mem[ 297] = 48'h01F81657181C;  // start= 504 dur= 22 midi= 43 vel= 70 slot= 0 pc= 7
        mem[ 298] = 48'h0210164D1808;  // start= 528 dur= 22 midi= 38 vel= 70 slot= 0 pc= 2
        mem[ 299] = 48'h02104881A450;  // start= 528 dur= 72 midi= 64 vel=105 slot= 1 pc= 4
        mem[ 300] = 48'h02104887A49C;  // start= 528 dur= 72 midi= 67 vel=105 slot= 2 pc= 7
        mem[ 301] = 48'h02104891A4C0;  // start= 528 dur= 72 midi= 72 vel=105 slot= 3 pc= 0
        mem[ 302] = 48'h02104899A510;  // start= 528 dur= 72 midi= 76 vel=105 slot= 4 pc= 4
        mem[ 303] = 48'h0228165B1824;  // start= 552 dur= 22 midi= 45 vel= 70 slot= 0 pc= 9
        mem[ 304] = 48'h024016611800;  // start= 576 dur= 22 midi= 48 vel= 70 slot= 0 pc= 0
        mem[ 305] = 48'h02581657181C;  // start= 600 dur= 22 midi= 43 vel= 70 slot= 0 pc= 7
        mem[ 306] = 48'h02581879A440;  // start= 600 dur= 24 midi= 60 vel=105 slot= 1 pc= 0
        mem[ 307] = 48'h02581891A480;  // start= 600 dur= 24 midi= 72 vel=105 slot= 2 pc= 0
        mem[ 308] = 48'h0270164D3008;  // start= 624 dur= 22 midi= 38 vel= 76 slot= 0 pc= 2
        mem[ 309] = 48'h0270907DA448;  // start= 624 dur=144 midi= 62 vel=105 slot= 1 pc= 2
        mem[ 310] = 48'h02709083A494;  // start= 624 dur=144 midi= 65 vel=105 slot= 2 pc= 5
        mem[ 311] = 48'h0270908BA4E4;  // start= 624 dur=144 midi= 69 vel=105 slot= 3 pc= 9
        mem[ 312] = 48'h02709095A508;  // start= 624 dur=144 midi= 74 vel=105 slot= 4 pc= 2
        mem[ 313] = 48'h028816651808;  // start= 648 dur= 22 midi= 50 vel= 70 slot= 0 pc= 2
        mem[ 314] = 48'h02A0166B1814;  // start= 672 dur= 22 midi= 53 vel= 70 slot= 0 pc= 5
        mem[ 315] = 48'h02B816731824;  // start= 696 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 316] = 48'h02D0167D1808;  // start= 720 dur= 22 midi= 62 vel= 70 slot= 0 pc= 2
        mem[ 317] = 48'h02E816731824;  // start= 744 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 318] = 48'h0300166B1814;  // start= 768 dur= 22 midi= 53 vel= 70 slot= 0 pc= 5
        mem[ 319] = 48'h0300308BA464;  // start= 768 dur= 48 midi= 69 vel=105 slot= 1 pc= 9
        mem[ 320] = 48'h030030A3A4A4;  // start= 768 dur= 48 midi= 81 vel=105 slot= 2 pc= 9
        mem[ 321] = 48'h031816651808;  // start= 792 dur= 22 midi= 50 vel= 70 slot= 0 pc= 2
        mem[ 322] = 48'h0330165B3024;  // start= 816 dur= 22 midi= 45 vel= 76 slot= 0 pc= 9
        mem[ 323] = 48'h03309091A440;  // start= 816 dur=144 midi= 72 vel=105 slot= 1 pc= 0
        mem[ 324] = 48'h03309099A490;  // start= 816 dur=144 midi= 76 vel=105 slot= 2 pc= 4
        mem[ 325] = 48'h0330909FA4DC;  // start= 816 dur=144 midi= 79 vel=105 slot= 3 pc= 7
        mem[ 326] = 48'h033090A9A500;  // start= 816 dur=144 midi= 84 vel=105 slot= 4 pc= 0
        mem[ 327] = 48'h034816731824;  // start= 840 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 328] = 48'h036016791800;  // start= 864 dur= 22 midi= 60 vel= 70 slot= 0 pc= 0
        mem[ 329] = 48'h037816811810;  // start= 888 dur= 22 midi= 64 vel= 70 slot= 0 pc= 4
        mem[ 330] = 48'h0390168B1824;  // start= 912 dur= 22 midi= 69 vel= 70 slot= 0 pc= 9
        mem[ 331] = 48'h03A816811810;  // start= 936 dur= 22 midi= 64 vel= 70 slot= 0 pc= 4
        mem[ 332] = 48'h03C016791800;  // start= 960 dur= 22 midi= 60 vel= 70 slot= 0 pc= 0
        mem[ 333] = 48'h03C0308FA46C;  // start= 960 dur= 48 midi= 71 vel=105 slot= 1 pc=11
        mem[ 334] = 48'h03C030A7A4AC;  // start= 960 dur= 48 midi= 83 vel=105 slot= 2 pc=11
        mem[ 335] = 48'h03D816731824;  // start= 984 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 336] = 48'h03F016513010;  // start=1008 dur= 22 midi= 40 vel= 76 slot= 0 pc= 4
        mem[ 337] = 48'h03F03091A440;  // start=1008 dur= 48 midi= 72 vel=105 slot= 1 pc= 0
        mem[ 338] = 48'h03F03099A490;  // start=1008 dur= 48 midi= 76 vel=105 slot= 2 pc= 4
        mem[ 339] = 48'h03F0309FA4DC;  // start=1008 dur= 48 midi= 79 vel=105 slot= 3 pc= 7
        mem[ 340] = 48'h03F030A9A500;  // start=1008 dur= 48 midi= 84 vel=105 slot= 4 pc= 0
        mem[ 341] = 48'h0408165F182C;  // start=1032 dur= 22 midi= 47 vel= 70 slot= 0 pc=11
        mem[ 342] = 48'h0420166B1814;  // start=1056 dur= 22 midi= 53 vel= 70 slot= 0 pc= 5
        mem[ 343] = 48'h04203095A448;  // start=1056 dur= 48 midi= 74 vel=105 slot= 1 pc= 2
        mem[ 344] = 48'h042030ADA488;  // start=1056 dur= 48 midi= 86 vel=105 slot= 2 pc= 2
        mem[ 345] = 48'h043816731824;  // start=1080 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 346] = 48'h04501657181C;  // start=1104 dur= 22 midi= 43 vel= 70 slot= 0 pc= 7
        mem[ 347] = 48'h0450488FA46C;  // start=1104 dur= 72 midi= 71 vel=105 slot= 1 pc=11
        mem[ 348] = 48'h04504895A488;  // start=1104 dur= 72 midi= 74 vel=105 slot= 2 pc= 2
        mem[ 349] = 48'h0450489FA4DC;  // start=1104 dur= 72 midi= 79 vel=105 slot= 3 pc= 7
        mem[ 350] = 48'h045048A7A52C;  // start=1104 dur= 72 midi= 83 vel=105 slot= 4 pc=11
        mem[ 351] = 48'h046816651808;  // start=1128 dur= 22 midi= 50 vel= 70 slot= 0 pc= 2
        mem[ 352] = 48'h0480166F181C;  // start=1152 dur= 22 midi= 55 vel= 70 slot= 0 pc= 7
        mem[ 353] = 48'h04981677182C;  // start=1176 dur= 22 midi= 59 vel= 70 slot= 0 pc=11
        mem[ 354] = 48'h04981887A45C;  // start=1176 dur= 24 midi= 67 vel=105 slot= 1 pc= 7
        mem[ 355] = 48'h0498189FA49C;  // start=1176 dur= 24 midi= 79 vel=105 slot= 2 pc= 7
        mem[ 356] = 48'h04B0165B3024;  // start=1200 dur= 22 midi= 45 vel= 76 slot= 0 pc= 9
        mem[ 357] = 48'h04B0908BA464;  // start=1200 dur=144 midi= 69 vel=105 slot= 1 pc= 9
        mem[ 358] = 48'h04B09093A484;  // start=1200 dur=144 midi= 73 vel=105 slot= 2 pc= 1
        mem[ 359] = 48'h04B09099A4D0;  // start=1200 dur=144 midi= 76 vel=105 slot= 3 pc= 4
        mem[ 360] = 48'h04B090A3A524;  // start=1200 dur=144 midi= 81 vel=105 slot= 4 pc= 9
        mem[ 361] = 48'h04C816691810;  // start=1224 dur= 22 midi= 52 vel= 70 slot= 0 pc= 4
        mem[ 362] = 48'h04E016731824;  // start=1248 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 363] = 48'h04F81677182C;  // start=1272 dur= 22 midi= 59 vel= 70 slot= 0 pc=11
        mem[ 364] = 48'h0510167B1804;  // start=1296 dur= 22 midi= 61 vel= 70 slot= 0 pc= 1
        mem[ 365] = 48'h052816811810;  // start=1320 dur= 22 midi= 64 vel= 70 slot= 0 pc= 4
        mem[ 366] = 48'h05401873A424;  // start=1344 dur= 24 midi= 57 vel=105 slot= 0 pc= 9
        mem[ 367] = 48'h05581877A42C;  // start=1368 dur= 24 midi= 59 vel=105 slot= 0 pc=11
        mem[ 368] = 48'h0570307BA404;  // start=1392 dur= 48 midi= 61 vel=105 slot= 0 pc= 1
        mem[ 369] = 48'h05A0308BA424;  // start=1440 dur= 48 midi= 69 vel=105 slot= 0 pc= 9
        mem[ 370] = 48'h05A030A3A464;  // start=1440 dur= 48 midi= 81 vel=105 slot= 1 pc= 9
        mem[ 371] = 48'h05D03091A400;  // start=1488 dur= 48 midi= 72 vel=105 slot= 0 pc= 0
        mem[ 372] = 48'h05D030A9A440;  // start=1488 dur= 48 midi= 84 vel=105 slot= 1 pc= 0
        mem[ 373] = 48'h06003099A410;  // start=1536 dur= 48 midi= 76 vel=105 slot= 0 pc= 4
        mem[ 374] = 48'h060030B1A450;  // start=1536 dur= 48 midi= 88 vel=105 slot= 1 pc= 4
        mem[ 375] = 48'h0630164D2408;  // start=1584 dur= 22 midi= 38 vel= 73 slot= 0 pc= 2
        mem[ 376] = 48'h06304895A448;  // start=1584 dur= 72 midi= 74 vel=105 slot= 1 pc= 2
        mem[ 377] = 48'h0630489BA494;  // start=1584 dur= 72 midi= 77 vel=105 slot= 2 pc= 5
        mem[ 378] = 48'h063048A3A4E4;  // start=1584 dur= 72 midi= 81 vel=105 slot= 3 pc= 9
        mem[ 379] = 48'h063048ADA508;  // start=1584 dur= 72 midi= 86 vel=105 slot= 4 pc= 2
        mem[ 380] = 48'h064816652408;  // start=1608 dur= 22 midi= 50 vel= 73 slot= 0 pc= 2
        mem[ 381] = 48'h0660166B2414;  // start=1632 dur= 22 midi= 53 vel= 73 slot= 0 pc= 5
        mem[ 382] = 48'h067816732424;  // start=1656 dur= 22 midi= 57 vel= 73 slot= 0 pc= 9
        mem[ 383] = 48'h0678188BA464;  // start=1656 dur= 24 midi= 69 vel=105 slot= 1 pc= 9
        mem[ 384] = 48'h06781899A490;  // start=1656 dur= 24 midi= 76 vel=105 slot= 2 pc= 4
        mem[ 385] = 48'h067818A3A4E4;  // start=1656 dur= 24 midi= 81 vel=105 slot= 3 pc= 9
        mem[ 386] = 48'h0690167D2408;  // start=1680 dur= 22 midi= 62 vel= 73 slot= 0 pc= 2
        mem[ 387] = 48'h0690608BA464;  // start=1680 dur= 96 midi= 69 vel=105 slot= 1 pc= 9
        mem[ 388] = 48'h06906099A490;  // start=1680 dur= 96 midi= 76 vel=105 slot= 2 pc= 4
        mem[ 389] = 48'h069060A3A4E4;  // start=1680 dur= 96 midi= 81 vel=105 slot= 3 pc= 9
        mem[ 390] = 48'h06A816732424;  // start=1704 dur= 22 midi= 57 vel= 73 slot= 0 pc= 9
        mem[ 391] = 48'h06C0166B1814;  // start=1728 dur= 22 midi= 53 vel= 70 slot= 0 pc= 5
        mem[ 392] = 48'h06D816651808;  // start=1752 dur= 22 midi= 50 vel= 70 slot= 0 pc= 2
        mem[ 393] = 48'h06F0164D3008;  // start=1776 dur= 22 midi= 38 vel= 76 slot= 0 pc= 2
        mem[ 394] = 48'h070816651808;  // start=1800 dur= 22 midi= 50 vel= 70 slot= 0 pc= 2
        mem[ 395] = 48'h0720166B1814;  // start=1824 dur= 22 midi= 53 vel= 70 slot= 0 pc= 5
        mem[ 396] = 48'h07203095A448;  // start=1824 dur= 48 midi= 74 vel=105 slot= 1 pc= 2
        mem[ 397] = 48'h0720309BA494;  // start=1824 dur= 48 midi= 77 vel=105 slot= 2 pc= 5
        mem[ 398] = 48'h072030ADA4C8;  // start=1824 dur= 48 midi= 86 vel=105 slot= 3 pc= 2
        mem[ 399] = 48'h073816731824;  // start=1848 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 400] = 48'h0750167D1808;  // start=1872 dur= 22 midi= 62 vel= 70 slot= 0 pc= 2
        mem[ 401] = 48'h0750308BA464;  // start=1872 dur= 48 midi= 69 vel=105 slot= 1 pc= 9
        mem[ 402] = 48'h07503095A488;  // start=1872 dur= 48 midi= 74 vel=105 slot= 2 pc= 2
        mem[ 403] = 48'h075030A3A4E4;  // start=1872 dur= 48 midi= 81 vel=105 slot= 3 pc= 9
        mem[ 404] = 48'h076816731824;  // start=1896 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 405] = 48'h0780166B1814;  // start=1920 dur= 22 midi= 53 vel= 70 slot= 0 pc= 5
        mem[ 406] = 48'h07803095A448;  // start=1920 dur= 48 midi= 74 vel=105 slot= 1 pc= 2
        mem[ 407] = 48'h0780309BA494;  // start=1920 dur= 48 midi= 77 vel=105 slot= 2 pc= 5
        mem[ 408] = 48'h078030ADA4C8;  // start=1920 dur= 48 midi= 86 vel=105 slot= 3 pc= 2
        mem[ 409] = 48'h079816651808;  // start=1944 dur= 22 midi= 50 vel= 70 slot= 0 pc= 2
        mem[ 410] = 48'h07B0165B3024;  // start=1968 dur= 22 midi= 45 vel= 76 slot= 0 pc= 9
        mem[ 411] = 48'h07B04899A450;  // start=1968 dur= 72 midi= 76 vel=105 slot= 1 pc= 4
        mem[ 412] = 48'h07B048A3A4A4;  // start=1968 dur= 72 midi= 81 vel=105 slot= 2 pc= 9
        mem[ 413] = 48'h07B048A9A4C0;  // start=1968 dur= 72 midi= 84 vel=105 slot= 3 pc= 0
        mem[ 414] = 48'h07B048B1A510;  // start=1968 dur= 72 midi= 88 vel=105 slot= 4 pc= 4
        mem[ 415] = 48'h07C816731824;  // start=1992 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 416] = 48'h07E016791800;  // start=2016 dur= 22 midi= 60 vel= 70 slot= 0 pc= 0
        mem[ 417] = 48'h07F816811810;  // start=2040 dur= 22 midi= 64 vel= 70 slot= 0 pc= 4
        mem[ 418] = 48'h07F8188BA464;  // start=2040 dur= 24 midi= 69 vel=105 slot= 1 pc= 9
        mem[ 419] = 48'h07F81899A490;  // start=2040 dur= 24 midi= 76 vel=105 slot= 2 pc= 4
        mem[ 420] = 48'h07F818A3A4E4;  // start=2040 dur= 24 midi= 81 vel=105 slot= 3 pc= 9
        mem[ 421] = 48'h0810608BA424;  // start=2064 dur= 96 midi= 69 vel=105 slot= 0 pc= 9
        mem[ 422] = 48'h0810168B1864;  // start=2064 dur= 22 midi= 69 vel= 70 slot= 1 pc= 9
        mem[ 423] = 48'h08106099A490;  // start=2064 dur= 96 midi= 76 vel=105 slot= 2 pc= 4
        mem[ 424] = 48'h081060A3A4E4;  // start=2064 dur= 96 midi= 81 vel=105 slot= 3 pc= 9
        mem[ 425] = 48'h082816811850;  // start=2088 dur= 22 midi= 64 vel= 70 slot= 1 pc= 4
        mem[ 426] = 48'h084016791840;  // start=2112 dur= 22 midi= 60 vel= 70 slot= 1 pc= 0
        mem[ 427] = 48'h085816731864;  // start=2136 dur= 22 midi= 57 vel= 70 slot= 1 pc= 9
        mem[ 428] = 48'h0870165B3024;  // start=2160 dur= 22 midi= 45 vel= 76 slot= 0 pc= 9
        mem[ 429] = 48'h088816731824;  // start=2184 dur= 22 midi= 57 vel= 70 slot= 0 pc= 9
        mem[ 430] = 48'h08A016791800;  // start=2208 dur= 22 midi= 60 vel= 70 slot= 0 pc= 0
        mem[ 431] = 48'h08B816811810;  // start=2232 dur= 22 midi= 64 vel= 70 slot= 0 pc= 4
        mem[ 432] = 48'h08D01657181C;  // start=2256 dur= 22 midi= 43 vel= 70 slot= 0 pc= 7
        mem[ 433] = 48'h08D03087A45C;  // start=2256 dur= 48 midi= 67 vel=105 slot= 1 pc= 7
        mem[ 434] = 48'h08D0309FA49C;  // start=2256 dur= 48 midi= 79 vel=105 slot= 2 pc= 7
        mem[ 435] = 48'h08E8166F181C;  // start=2280 dur= 22 midi= 55 vel= 70 slot= 0 pc= 7
    end
    always @(posedge clk) data <= mem[{song_sel[0], addr}];
endmodule

// ----------------------------------------------------------------------------
// 每首曲子的头部信息。song_sel 越界按第 0 首处理，事件数 0 表示空曲。
// ----------------------------------------------------------------------------
module poly_song_info (
    input  wire [1:0]  song_sel,
    output wire [7:0]  events,
    output wire [15:0] frames_per_tick,
    output wire [15:0] length_ticks
);
    // 连续赋值而不是 always @*：0 时刻也要有确定值，否则走带会卡在 X。
    assign events =
        (song_sel == 2'd0) ? 8'd120 :
        (song_sel == 2'd1) ? 8'd180 :
        8'd0;
    assign frames_per_tick =
        (song_sel == 2'd0) ? 16'd500 :
        (song_sel == 2'd1) ? 16'd625 :
        16'd500;
    assign length_ticks =
        (song_sel == 2'd0) ? 16'd1920 :
        (song_sel == 2'd1) ? 16'd2304 :
        16'd0;
endmodule
