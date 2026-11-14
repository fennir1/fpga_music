`timescale 1ns/1ps
// ============================================================================
// 本文件由 tools/song2rom.py 自动生成，请勿手改；改谱请改 songs/*.song。
// 事件字 36 位：[35:20] 起始 tick  [19:12] 时长 tick  [11:5] 音高  [4:0] 力度
// 音高是绝对 MIDI（0..127）：音序器取 note%12 作 12 键槽号，
// LED 按音名点灯，八度另走 next_octave/cur_octave 给 LCD 提示。
// 1 tick = 1/48 拍；每首曲子占 256 个字，最多 4 首。
//
//   [0] 01_jasmine.song 茉莉花（江苏民歌）        65 事件, 2736 tick, 45.6 s, 75 BPM
//   [1] 02_twinkle.song 小星星              42 事件, 2352 tick, 24.5 s, 120 BPM
//   [2] 03_canon.song 卡农（Pachelbel，高潮段） 84 事件,  690 tick, 28.8 s, 30 BPM
//   [3] 04_fur_elise.song 致爱丽丝（主题 + 发展段）   66 事件, 1224 tick, 20.4 s, 75 BPM
// ============================================================================
module autoplay_song_rom (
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
        // ---- [0] 茉莉花（江苏民歌），65 个事件 ----
        mem[   0] = 36'h003030859;  // start=   48 dur= 48 note= 66 vel=25
        mem[   1] = 36'h006018859;  // start=   96 dur= 24 note= 66 vel=25
        mem[   2] = 36'h0078188B9;  // start=  120 dur= 24 note= 69 vel=25
        mem[   3] = 36'h0090308F9;  // start=  144 dur= 48 note= 71 vel=25
        mem[   4] = 36'h00C018959;  // start=  192 dur= 24 note= 74 vel=25
        mem[   5] = 36'h00D818959;  // start=  216 dur= 24 note= 74 vel=25
        mem[   6] = 36'h00F0308B9;  // start=  240 dur= 48 note= 69 vel=25
        mem[   7] = 36'h0120188B9;  // start=  288 dur= 24 note= 69 vel=25
        mem[   8] = 36'h0138188F9;  // start=  312 dur= 24 note= 71 vel=25
        mem[   9] = 36'h0150608B9;  // start=  336 dur= 96 note= 69 vel=25
        mem[  10] = 36'h01B030859;  // start=  432 dur= 48 note= 66 vel=25
        mem[  11] = 36'h01E018859;  // start=  480 dur= 24 note= 66 vel=25
        mem[  12] = 36'h01F8188B9;  // start=  504 dur= 24 note= 69 vel=25
        mem[  13] = 36'h0210308F9;  // start=  528 dur= 48 note= 71 vel=25
        mem[  14] = 36'h024018959;  // start=  576 dur= 24 note= 74 vel=25
        mem[  15] = 36'h025818959;  // start=  600 dur= 24 note= 74 vel=25
        mem[  16] = 36'h0270308B9;  // start=  624 dur= 48 note= 69 vel=25
        mem[  17] = 36'h02A0188B9;  // start=  672 dur= 24 note= 69 vel=25
        mem[  18] = 36'h02B8188F9;  // start=  696 dur= 24 note= 71 vel=25
        mem[  19] = 36'h02D0608B9;  // start=  720 dur= 96 note= 69 vel=25
        mem[  20] = 36'h0330308B9;  // start=  816 dur= 48 note= 69 vel=25
        mem[  21] = 36'h0360188B9;  // start=  864 dur= 24 note= 69 vel=25
        mem[  22] = 36'h0378188B9;  // start=  888 dur= 24 note= 69 vel=25
        mem[  23] = 36'h039030859;  // start=  912 dur= 48 note= 66 vel=25
        mem[  24] = 36'h03C0308B9;  // start=  960 dur= 48 note= 69 vel=25
        mem[  25] = 36'h03F0308F9;  // start= 1008 dur= 48 note= 71 vel=25
        mem[  26] = 36'h0420308F9;  // start= 1056 dur= 48 note= 71 vel=25
        mem[  27] = 36'h0450608B9;  // start= 1104 dur= 96 note= 69 vel=25
        mem[  28] = 36'h04B030859;  // start= 1200 dur= 48 note= 66 vel=25
        mem[  29] = 36'h04E018819;  // start= 1248 dur= 24 note= 64 vel=25
        mem[  30] = 36'h04F818859;  // start= 1272 dur= 24 note= 66 vel=25
        mem[  31] = 36'h0510308B9;  // start= 1296 dur= 48 note= 69 vel=25
        mem[  32] = 36'h054018859;  // start= 1344 dur= 24 note= 66 vel=25
        mem[  33] = 36'h055818819;  // start= 1368 dur= 24 note= 64 vel=25
        mem[  34] = 36'h0570307D9;  // start= 1392 dur= 48 note= 62 vel=25
        mem[  35] = 36'h05A0187D9;  // start= 1440 dur= 24 note= 62 vel=25
        mem[  36] = 36'h05B818819;  // start= 1464 dur= 24 note= 64 vel=25
        mem[  37] = 36'h05D0607D9;  // start= 1488 dur= 96 note= 62 vel=25
        mem[  38] = 36'h063030859;  // start= 1584 dur= 48 note= 66 vel=25
        mem[  39] = 36'h066018819;  // start= 1632 dur= 24 note= 64 vel=25
        mem[  40] = 36'h0678187D9;  // start= 1656 dur= 24 note= 62 vel=25
        mem[  41] = 36'h069030859;  // start= 1680 dur= 48 note= 66 vel=25
        mem[  42] = 36'h06C018819;  // start= 1728 dur= 24 note= 64 vel=25
        mem[  43] = 36'h06D818859;  // start= 1752 dur= 24 note= 66 vel=25
        mem[  44] = 36'h06F0188B9;  // start= 1776 dur= 24 note= 69 vel=25
        mem[  45] = 36'h0708188F9;  // start= 1800 dur= 24 note= 71 vel=25
        mem[  46] = 36'h072030959;  // start= 1824 dur= 48 note= 74 vel=25
        mem[  47] = 36'h0750608B9;  // start= 1872 dur= 96 note= 69 vel=25
        mem[  48] = 36'h07B030819;  // start= 1968 dur= 48 note= 64 vel=25
        mem[  49] = 36'h07E018859;  // start= 2016 dur= 24 note= 66 vel=25
        mem[  50] = 36'h07F8188B9;  // start= 2040 dur= 24 note= 69 vel=25
        mem[  51] = 36'h081030819;  // start= 2064 dur= 48 note= 64 vel=25
        mem[  52] = 36'h084018859;  // start= 2112 dur= 24 note= 66 vel=25
        mem[  53] = 36'h0858187D9;  // start= 2136 dur= 24 note= 62 vel=25
        mem[  54] = 36'h0870308F9;  // start= 2160 dur= 48 note= 71 vel=25
        mem[  55] = 36'h08A0908B9;  // start= 2208 dur=144 note= 69 vel=25
        mem[  56] = 36'h0930308F9;  // start= 2352 dur= 48 note= 71 vel=25
        mem[  57] = 36'h096018959;  // start= 2400 dur= 24 note= 74 vel=25
        mem[  58] = 36'h097818999;  // start= 2424 dur= 24 note= 76 vel=25
        mem[  59] = 36'h0990309D9;  // start= 2448 dur= 48 note= 78 vel=25
        mem[  60] = 36'h09C018959;  // start= 2496 dur= 24 note= 74 vel=25
        mem[  61] = 36'h09D818999;  // start= 2520 dur= 24 note= 76 vel=25
        mem[  62] = 36'h09F018959;  // start= 2544 dur= 24 note= 74 vel=25
        mem[  63] = 36'h0A08188F9;  // start= 2568 dur= 24 note= 71 vel=25
        mem[  64] = 36'h0A20908B9;  // start= 2592 dur=144 note= 69 vel=25
        // ---- [1] 小星星，42 个事件 ----
        mem[ 256] = 36'h003030799;  // start=   48 dur= 48 note= 60 vel=25
        mem[ 257] = 36'h006030799;  // start=   96 dur= 48 note= 60 vel=25
        mem[ 258] = 36'h009030879;  // start=  144 dur= 48 note= 67 vel=25
        mem[ 259] = 36'h00C030879;  // start=  192 dur= 48 note= 67 vel=25
        mem[ 260] = 36'h00F0308B9;  // start=  240 dur= 48 note= 69 vel=25
        mem[ 261] = 36'h0120308B9;  // start=  288 dur= 48 note= 69 vel=25
        mem[ 262] = 36'h015060879;  // start=  336 dur= 96 note= 67 vel=25
        mem[ 263] = 36'h01B030839;  // start=  432 dur= 48 note= 65 vel=25
        mem[ 264] = 36'h01E030839;  // start=  480 dur= 48 note= 65 vel=25
        mem[ 265] = 36'h021030819;  // start=  528 dur= 48 note= 64 vel=25
        mem[ 266] = 36'h024030819;  // start=  576 dur= 48 note= 64 vel=25
        mem[ 267] = 36'h0270307D9;  // start=  624 dur= 48 note= 62 vel=25
        mem[ 268] = 36'h02A0307D9;  // start=  672 dur= 48 note= 62 vel=25
        mem[ 269] = 36'h02D060799;  // start=  720 dur= 96 note= 60 vel=25
        mem[ 270] = 36'h033030879;  // start=  816 dur= 48 note= 67 vel=25
        mem[ 271] = 36'h036030879;  // start=  864 dur= 48 note= 67 vel=25
        mem[ 272] = 36'h039030839;  // start=  912 dur= 48 note= 65 vel=25
        mem[ 273] = 36'h03C030839;  // start=  960 dur= 48 note= 65 vel=25
        mem[ 274] = 36'h03F030819;  // start= 1008 dur= 48 note= 64 vel=25
        mem[ 275] = 36'h042030819;  // start= 1056 dur= 48 note= 64 vel=25
        mem[ 276] = 36'h0450607D9;  // start= 1104 dur= 96 note= 62 vel=25
        mem[ 277] = 36'h04B030879;  // start= 1200 dur= 48 note= 67 vel=25
        mem[ 278] = 36'h04E030879;  // start= 1248 dur= 48 note= 67 vel=25
        mem[ 279] = 36'h051030839;  // start= 1296 dur= 48 note= 65 vel=25
        mem[ 280] = 36'h054030839;  // start= 1344 dur= 48 note= 65 vel=25
        mem[ 281] = 36'h057030819;  // start= 1392 dur= 48 note= 64 vel=25
        mem[ 282] = 36'h05A030819;  // start= 1440 dur= 48 note= 64 vel=25
        mem[ 283] = 36'h05D0607D9;  // start= 1488 dur= 96 note= 62 vel=25
        mem[ 284] = 36'h063030799;  // start= 1584 dur= 48 note= 60 vel=25
        mem[ 285] = 36'h066030799;  // start= 1632 dur= 48 note= 60 vel=25
        mem[ 286] = 36'h069030879;  // start= 1680 dur= 48 note= 67 vel=25
        mem[ 287] = 36'h06C030879;  // start= 1728 dur= 48 note= 67 vel=25
        mem[ 288] = 36'h06F0308B9;  // start= 1776 dur= 48 note= 69 vel=25
        mem[ 289] = 36'h0720308B9;  // start= 1824 dur= 48 note= 69 vel=25
        mem[ 290] = 36'h075060879;  // start= 1872 dur= 96 note= 67 vel=25
        mem[ 291] = 36'h07B030839;  // start= 1968 dur= 48 note= 65 vel=25
        mem[ 292] = 36'h07E030839;  // start= 2016 dur= 48 note= 65 vel=25
        mem[ 293] = 36'h081030819;  // start= 2064 dur= 48 note= 64 vel=25
        mem[ 294] = 36'h084030819;  // start= 2112 dur= 48 note= 64 vel=25
        mem[ 295] = 36'h0870307D9;  // start= 2160 dur= 48 note= 62 vel=25
        mem[ 296] = 36'h08A0307D9;  // start= 2208 dur= 48 note= 62 vel=25
        mem[ 297] = 36'h08D060799;  // start= 2256 dur= 96 note= 60 vel=25
        // ---- [2] 卡农（Pachelbel，高潮段），84 个事件 ----
        mem[ 512] = 36'h00300CA39;  // start=   48 dur= 12 note= 81 vel=25
        mem[ 513] = 36'h003C069D9;  // start=   60 dur=  6 note= 78 vel=25
        mem[ 514] = 36'h0042069F9;  // start=   66 dur=  6 note= 79 vel=25
        mem[ 515] = 36'h00480CA39;  // start=   72 dur= 12 note= 81 vel=25
        mem[ 516] = 36'h0054069D9;  // start=   84 dur=  6 note= 78 vel=25
        mem[ 517] = 36'h005A069F9;  // start=   90 dur=  6 note= 79 vel=25
        mem[ 518] = 36'h006006A39;  // start=   96 dur=  6 note= 81 vel=25
        mem[ 519] = 36'h0066068B9;  // start=  102 dur=  6 note= 69 vel=25
        mem[ 520] = 36'h006C068F9;  // start=  108 dur=  6 note= 71 vel=25
        mem[ 521] = 36'h007206939;  // start=  114 dur=  6 note= 73 vel=25
        mem[ 522] = 36'h007806959;  // start=  120 dur=  6 note= 74 vel=25
        mem[ 523] = 36'h007E06999;  // start=  126 dur=  6 note= 76 vel=25
        mem[ 524] = 36'h0084069D9;  // start=  132 dur=  6 note= 78 vel=25
        mem[ 525] = 36'h008A069F9;  // start=  138 dur=  6 note= 79 vel=25
        mem[ 526] = 36'h00900C9D9;  // start=  144 dur= 12 note= 78 vel=25
        mem[ 527] = 36'h009C06959;  // start=  156 dur=  6 note= 74 vel=25
        mem[ 528] = 36'h00A206999;  // start=  162 dur=  6 note= 76 vel=25
        mem[ 529] = 36'h00A80C9D9;  // start=  168 dur= 12 note= 78 vel=25
        mem[ 530] = 36'h00B406859;  // start=  180 dur=  6 note= 66 vel=25
        mem[ 531] = 36'h00BA06879;  // start=  186 dur=  6 note= 67 vel=25
        mem[ 532] = 36'h00C0068B9;  // start=  192 dur=  6 note= 69 vel=25
        mem[ 533] = 36'h00C6068F9;  // start=  198 dur=  6 note= 71 vel=25
        mem[ 534] = 36'h00CC068B9;  // start=  204 dur=  6 note= 69 vel=25
        mem[ 535] = 36'h00D206879;  // start=  210 dur=  6 note= 67 vel=25
        mem[ 536] = 36'h00D8068B9;  // start=  216 dur=  6 note= 69 vel=25
        mem[ 537] = 36'h00DE06859;  // start=  222 dur=  6 note= 66 vel=25
        mem[ 538] = 36'h00E406879;  // start=  228 dur=  6 note= 67 vel=25
        mem[ 539] = 36'h00EA068B9;  // start=  234 dur=  6 note= 69 vel=25
        mem[ 540] = 36'h00F00C879;  // start=  240 dur= 12 note= 67 vel=25
        mem[ 541] = 36'h00FC068F9;  // start=  252 dur=  6 note= 71 vel=25
        mem[ 542] = 36'h0102068B9;  // start=  258 dur=  6 note= 69 vel=25
        mem[ 543] = 36'h01080C879;  // start=  264 dur= 12 note= 67 vel=25
        mem[ 544] = 36'h011406859;  // start=  276 dur=  6 note= 66 vel=25
        mem[ 545] = 36'h011A06819;  // start=  282 dur=  6 note= 64 vel=25
        mem[ 546] = 36'h012006859;  // start=  288 dur=  6 note= 66 vel=25
        mem[ 547] = 36'h012606819;  // start=  294 dur=  6 note= 64 vel=25
        mem[ 548] = 36'h012C067D9;  // start=  300 dur=  6 note= 62 vel=25
        mem[ 549] = 36'h013206819;  // start=  306 dur=  6 note= 64 vel=25
        mem[ 550] = 36'h013806859;  // start=  312 dur=  6 note= 66 vel=25
        mem[ 551] = 36'h013E06879;  // start=  318 dur=  6 note= 67 vel=25
        mem[ 552] = 36'h0144068B9;  // start=  324 dur=  6 note= 69 vel=25
        mem[ 553] = 36'h014A068F9;  // start=  330 dur=  6 note= 71 vel=25
        mem[ 554] = 36'h01500C879;  // start=  336 dur= 12 note= 67 vel=25
        mem[ 555] = 36'h015C068F9;  // start=  348 dur=  6 note= 71 vel=25
        mem[ 556] = 36'h0162068B9;  // start=  354 dur=  6 note= 69 vel=25
        mem[ 557] = 36'h01680C8F9;  // start=  360 dur= 12 note= 71 vel=25
        mem[ 558] = 36'h017406939;  // start=  372 dur=  6 note= 73 vel=25
        mem[ 559] = 36'h017A06959;  // start=  378 dur=  6 note= 74 vel=25
        mem[ 560] = 36'h0180068B9;  // start=  384 dur=  6 note= 69 vel=25
        mem[ 561] = 36'h0186068F9;  // start=  390 dur=  6 note= 71 vel=25
        mem[ 562] = 36'h018C06939;  // start=  396 dur=  6 note= 73 vel=25
        mem[ 563] = 36'h019206959;  // start=  402 dur=  6 note= 74 vel=25
        mem[ 564] = 36'h019806999;  // start=  408 dur=  6 note= 76 vel=25
        mem[ 565] = 36'h019E069D9;  // start=  414 dur=  6 note= 78 vel=25
        mem[ 566] = 36'h01A4069F9;  // start=  420 dur=  6 note= 79 vel=25
        mem[ 567] = 36'h01AA06A39;  // start=  426 dur=  6 note= 81 vel=25
        mem[ 568] = 36'h01B00C9D9;  // start=  432 dur= 12 note= 78 vel=25
        mem[ 569] = 36'h01BC06959;  // start=  444 dur=  6 note= 74 vel=25
        mem[ 570] = 36'h01C206999;  // start=  450 dur=  6 note= 76 vel=25
        mem[ 571] = 36'h01C80C9D9;  // start=  456 dur= 12 note= 78 vel=25
        mem[ 572] = 36'h01D406999;  // start=  468 dur=  6 note= 76 vel=25
        mem[ 573] = 36'h01DA06959;  // start=  474 dur=  6 note= 74 vel=25
        mem[ 574] = 36'h01E006999;  // start=  480 dur=  6 note= 76 vel=25
        mem[ 575] = 36'h01E606939;  // start=  486 dur=  6 note= 73 vel=25
        mem[ 576] = 36'h01EC06959;  // start=  492 dur=  6 note= 74 vel=25
        mem[ 577] = 36'h01F206999;  // start=  498 dur=  6 note= 76 vel=25
        mem[ 578] = 36'h01F8069D9;  // start=  504 dur=  6 note= 78 vel=25
        mem[ 579] = 36'h01FE06999;  // start=  510 dur=  6 note= 76 vel=25
        mem[ 580] = 36'h020406959;  // start=  516 dur=  6 note= 74 vel=25
        mem[ 581] = 36'h020A06939;  // start=  522 dur=  6 note= 73 vel=25
        mem[ 582] = 36'h02100C959;  // start=  528 dur= 12 note= 74 vel=25
        mem[ 583] = 36'h021C068F9;  // start=  540 dur=  6 note= 71 vel=25
        mem[ 584] = 36'h022206939;  // start=  546 dur=  6 note= 73 vel=25
        mem[ 585] = 36'h02280C959;  // start=  552 dur= 12 note= 74 vel=25
        mem[ 586] = 36'h0234067D9;  // start=  564 dur=  6 note= 62 vel=25
        mem[ 587] = 36'h023A06819;  // start=  570 dur=  6 note= 64 vel=25
        mem[ 588] = 36'h024006859;  // start=  576 dur=  6 note= 66 vel=25
        mem[ 589] = 36'h024606879;  // start=  582 dur=  6 note= 67 vel=25
        mem[ 590] = 36'h024C06859;  // start=  588 dur=  6 note= 66 vel=25
        mem[ 591] = 36'h025206819;  // start=  594 dur=  6 note= 64 vel=25
        mem[ 592] = 36'h025806859;  // start=  600 dur=  6 note= 66 vel=25
        mem[ 593] = 36'h025E06959;  // start=  606 dur=  6 note= 74 vel=25
        mem[ 594] = 36'h026406939;  // start=  612 dur=  6 note= 73 vel=25
        mem[ 595] = 36'h026A48959;  // start=  618 dur= 72 note= 74 vel=25
        // ---- [3] 致爱丽丝（主题 + 发展段），66 个事件 ----
        mem[ 768] = 36'h00300C999;  // start=   48 dur= 12 note= 76 vel=25
        mem[ 769] = 36'h003C0C979;  // start=   60 dur= 12 note= 75 vel=25
        mem[ 770] = 36'h00480C999;  // start=   72 dur= 12 note= 76 vel=25
        mem[ 771] = 36'h00540C979;  // start=   84 dur= 12 note= 75 vel=25
        mem[ 772] = 36'h00600C999;  // start=   96 dur= 12 note= 76 vel=25
        mem[ 773] = 36'h006C0C8F9;  // start=  108 dur= 12 note= 71 vel=25
        mem[ 774] = 36'h00780C959;  // start=  120 dur= 12 note= 74 vel=25
        mem[ 775] = 36'h00840C919;  // start=  132 dur= 12 note= 72 vel=25
        mem[ 776] = 36'h0090308B9;  // start=  144 dur= 48 note= 69 vel=25
        mem[ 777] = 36'h00C00C799;  // start=  192 dur= 12 note= 60 vel=25
        mem[ 778] = 36'h00CC0C819;  // start=  204 dur= 12 note= 64 vel=25
        mem[ 779] = 36'h00D80C8B9;  // start=  216 dur= 12 note= 69 vel=25
        mem[ 780] = 36'h00E4248F9;  // start=  228 dur= 36 note= 71 vel=25
        mem[ 781] = 36'h01080C819;  // start=  264 dur= 12 note= 64 vel=25
        mem[ 782] = 36'h01140C899;  // start=  276 dur= 12 note= 68 vel=25
        mem[ 783] = 36'h01200C8F9;  // start=  288 dur= 12 note= 71 vel=25
        mem[ 784] = 36'h012C24919;  // start=  300 dur= 36 note= 72 vel=25
        mem[ 785] = 36'h01500C999;  // start=  336 dur= 12 note= 76 vel=25
        mem[ 786] = 36'h015C0C979;  // start=  348 dur= 12 note= 75 vel=25
        mem[ 787] = 36'h01680C999;  // start=  360 dur= 12 note= 76 vel=25
        mem[ 788] = 36'h01740C979;  // start=  372 dur= 12 note= 75 vel=25
        mem[ 789] = 36'h01800C999;  // start=  384 dur= 12 note= 76 vel=25
        mem[ 790] = 36'h018C0C8F9;  // start=  396 dur= 12 note= 71 vel=25
        mem[ 791] = 36'h01980C959;  // start=  408 dur= 12 note= 74 vel=25
        mem[ 792] = 36'h01A40C919;  // start=  420 dur= 12 note= 72 vel=25
        mem[ 793] = 36'h01B0308B9;  // start=  432 dur= 48 note= 69 vel=25
        mem[ 794] = 36'h01E00C799;  // start=  480 dur= 12 note= 60 vel=25
        mem[ 795] = 36'h01EC0C819;  // start=  492 dur= 12 note= 64 vel=25
        mem[ 796] = 36'h01F80C8B9;  // start=  504 dur= 12 note= 69 vel=25
        mem[ 797] = 36'h0204248F9;  // start=  516 dur= 36 note= 71 vel=25
        mem[ 798] = 36'h02280C819;  // start=  552 dur= 12 note= 64 vel=25
        mem[ 799] = 36'h02340C919;  // start=  564 dur= 12 note= 72 vel=25
        mem[ 800] = 36'h02400C8F9;  // start=  576 dur= 12 note= 71 vel=25
        mem[ 801] = 36'h024C248B9;  // start=  588 dur= 36 note= 69 vel=25
        mem[ 802] = 36'h02700C8F9;  // start=  624 dur= 12 note= 71 vel=25
        mem[ 803] = 36'h027C0C919;  // start=  636 dur= 12 note= 72 vel=25
        mem[ 804] = 36'h02880C959;  // start=  648 dur= 12 note= 74 vel=25
        mem[ 805] = 36'h029424999;  // start=  660 dur= 36 note= 76 vel=25
        mem[ 806] = 36'h02B80C879;  // start=  696 dur= 12 note= 67 vel=25
        mem[ 807] = 36'h02C40C9B9;  // start=  708 dur= 12 note= 77 vel=25
        mem[ 808] = 36'h02D00C999;  // start=  720 dur= 12 note= 76 vel=25
        mem[ 809] = 36'h02DC24959;  // start=  732 dur= 36 note= 74 vel=25
        mem[ 810] = 36'h03000C839;  // start=  768 dur= 12 note= 65 vel=25
        mem[ 811] = 36'h030C0C999;  // start=  780 dur= 12 note= 76 vel=25
        mem[ 812] = 36'h03180C959;  // start=  792 dur= 12 note= 74 vel=25
        mem[ 813] = 36'h032424919;  // start=  804 dur= 36 note= 72 vel=25
        mem[ 814] = 36'h03480C819;  // start=  840 dur= 12 note= 64 vel=25
        mem[ 815] = 36'h03540C959;  // start=  852 dur= 12 note= 74 vel=25
        mem[ 816] = 36'h03600C919;  // start=  864 dur= 12 note= 72 vel=25
        mem[ 817] = 36'h036C188F9;  // start=  876 dur= 24 note= 71 vel=25
        mem[ 818] = 36'h03840C819;  // start=  900 dur= 12 note= 64 vel=25
        mem[ 819] = 36'h03900C999;  // start=  912 dur= 12 note= 76 vel=25
        mem[ 820] = 36'h039C18999;  // start=  924 dur= 24 note= 76 vel=25
        mem[ 821] = 36'h03B418B19;  // start=  948 dur= 24 note= 88 vel=25
        mem[ 822] = 36'h03CC18979;  // start=  972 dur= 24 note= 75 vel=25
        mem[ 823] = 36'h03E418999;  // start=  996 dur= 24 note= 76 vel=25
        mem[ 824] = 36'h03FC0C979;  // start= 1020 dur= 12 note= 75 vel=25
        mem[ 825] = 36'h04080C999;  // start= 1032 dur= 12 note= 76 vel=25
        mem[ 826] = 36'h041418979;  // start= 1044 dur= 24 note= 75 vel=25
        mem[ 827] = 36'h042C0C999;  // start= 1068 dur= 12 note= 76 vel=25
        mem[ 828] = 36'h04380C979;  // start= 1080 dur= 12 note= 75 vel=25
        mem[ 829] = 36'h04440C999;  // start= 1092 dur= 12 note= 76 vel=25
        mem[ 830] = 36'h04500C8F9;  // start= 1104 dur= 12 note= 71 vel=25
        mem[ 831] = 36'h045C0C959;  // start= 1116 dur= 12 note= 74 vel=25
        mem[ 832] = 36'h046818919;  // start= 1128 dur= 24 note= 72 vel=25
        mem[ 833] = 36'h0480488B9;  // start= 1152 dur= 72 note= 69 vel=25
    end
    always @(posedge clk) data <= mem[{song_sel[1:0], addr}];
endmodule

// ----------------------------------------------------------------------------
// 每首曲子的头部信息。song_sel 越界时按第 0 首处理，事件数为 0 表示无曲。
// ----------------------------------------------------------------------------
module autoplay_song_info (
    input  wire [3:0]  song_sel,
    output wire [7:0]  events,
    output wire [15:0] frames_per_tick,
    output wire [15:0] length_ticks
);
    // 用连续赋值而不是 always @*：部分仿真器在 0 时刻不触发 always @*，
    // 会让 frames_per_tick 停在 X，走带直接卡死。连续赋值一定会求值。
    wire [1:0] sel = song_sel[1:0];
    assign events =
        (sel == 2'd0) ? 8'd 65 :
        (sel == 2'd1) ? 8'd 42 :
        (sel == 2'd2) ? 8'd 84 :
        (sel == 2'd3) ? 8'd 66 :
        8'd0;
    assign frames_per_tick =
        (sel == 2'd0) ? 16'd  800 :
        (sel == 2'd1) ? 16'd  500 :
        (sel == 2'd2) ? 16'd 2000 :
        (sel == 2'd3) ? 16'd  800 :
        16'd500;
    assign length_ticks =
        (sel == 2'd0) ? 16'd 2736 :
        (sel == 2'd1) ? 16'd 2352 :
        (sel == 2'd2) ? 16'd  690 :
        (sel == 2'd3) ? 16'd 1224 :
        16'd0;
endmodule

