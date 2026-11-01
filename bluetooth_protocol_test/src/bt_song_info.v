`timescale 1ns/1ps
// ============================================================================
// bt_song_info.v -- song_info 的替身，多带一份"下载槽"的头部信息
//
// 端口和 song_info 完全一致，所以 sequencer_core.v 里同样只要换实例名：
//
//     song_info   u_info (.song_sel, .events, .frames_per_tick, .length_ticks);
//     bt_song_info u_info(... 同上 + .dl_valid, .dl_events, .dl_fpt, .dl_length);
//
// 关键在 dl_valid：下载没成功时，下载槽报告 0 个事件。
//   音序器看到 song_events == 0 就知道"这首没东西"，不会去读 RAM 里的
//   半首歌，也不会把 X 打出去。
//
// frames_per_tick 是"每个 tick 走多少个 48 kHz 采样"，由 App 用
//   60000 / BPM
// 算好直接传过来。板子上没有除法器，传 BPM 的话还得现搭一个。
// ============================================================================
module bt_song_info (
    // ---- 与 song_info 同形的读口 ----
    input  wire [3:0]  song_sel,
    output wire [7:0]  events,
    output wire [15:0] frames_per_tick,
    output wire [15:0] length_ticks,

    // ---- 下载槽的头部（来自 bt_song_writer）----
    input  wire        dl_valid,
    input  wire [7:0]  dl_events,
    input  wire [15:0] dl_fpt,
    input  wire [15:0] dl_length
);

    wire [7:0]  rom_events;
    wire [15:0] rom_fpt;
    wire [15:0] rom_len;

    song_info u_info (
        .song_sel        (song_sel),
        .events          (rom_events),
        .frames_per_tick (rom_fpt),
        .length_ticks    (rom_len)
    );

    wire sel_dl = song_sel[3];

    // 没下载成功就报 0 个事件 —— 音序器据此把它当成空曲
    assign events          = sel_dl ? (dl_valid ? dl_events : 8'd0)    : rom_events;
    // 速度即使无效也给一个安全值，避免 0 导致 tick 永不前进（走带卡死）
    assign frames_per_tick = sel_dl ? (dl_valid ? dl_fpt    : 16'd500) : rom_fpt;
    assign length_ticks    = sel_dl ? (dl_valid ? dl_length : 16'd0)   : rom_len;

endmodule
