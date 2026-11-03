`timescale 1ns/1ps
// ============================================================================
// bt_song_ram.v -- song_rom 的可写替身
//
// 读口和 song_rom 完全一样（clk / song_sel / addr / data），
// 所以 sequencer_core.v 里只要把实例名换一下，模块内部一行都不用改：
//
//     song_rom   u_rom  (.clk, .song_sel, .addr, .data);
//     bt_song_ram u_rom (.clk, .song_sel, .addr, .data, .wr_en, .wr_addr, .wr_data);
//
// 槽位划分（靠 song_sel 的最高位区分）：
//   song_sel[3] == 0   读内置 ROM，和原来完全一致
//   song_sel[3] == 1   读下载槽，地址 0..MAX_EVENTS-1
//
// 这样 App 想放"我刚下载的那首"时选 8，不会和 4 首内置曲撞号。
//
// 为什么不做双缓冲：
//   下载失败时 RAM 里会留下半首歌。与其再备一份 9 Kbit 的备份 RAM，
//   不如在 bt_song_writer 里用 dl_valid 一个标志位把这一首整体作废 ——
//   bt_song_info 会报告 0 个事件，音序器根本不会去读它。
//   代价是"重下一首会冲掉上一首"，而重传只要 0.4 秒，可以接受。
// ============================================================================
module bt_song_ram #(
    parameter integer MAX_EVENTS = 256
)(
    // ---- 读口：与 song_rom 同形 ----
    input  wire        clk,
    input  wire [3:0]  song_sel,
    input  wire [7:0]  addr,
    output wire [35:0] data,

    // ---- 写口：只写下载槽，由 bt_song_writer 驱动 ----
    input  wire        wr_en,
    input  wire [7:0]  wr_addr,
    input  wire [35:0] wr_data
);

    // 下载槽的槽号。只要 song_sel[3]==1 就走这里，数值本身不参与寻址。
    localparam [3:0] DL_SLOT = 4'd8;

    wire sel_dl = song_sel[3];

    // ------------------------------------------------------------------
    // 内置 ROM（原样保留，不受下载影响）
    // ------------------------------------------------------------------
    wire [35:0] rom_data;
    song_rom u_rom (
        .clk      (clk),
        .song_sel (song_sel),
        .addr     (addr),
        .data     (rom_data)
    );

    // ------------------------------------------------------------------
    // 下载槽：一块简单双口 RAM（写口 + 读口）
    // ------------------------------------------------------------------
    reg [35:0] mem [0:MAX_EVENTS-1];
    reg [35:0] mem_q;

    integer i;
    initial begin
        // 初始化成"填充字"，起始 tick = 0xFFFF，音序器据此判定事件表结束。
        // 不初始化的话仿真里会看到一串 X，排查问题时噪音很大。
        for (i = 0; i < MAX_EVENTS; i = i + 1) mem[i] = 36'hFFFFFFFFF;
    end

    always @(posedge clk) begin
        if (wr_en && wr_addr < MAX_EVENTS) mem[wr_addr] <= wr_data;
    end

    // 读也是打一拍，和 song_rom 的延迟对齐，这样两条支路可以直接二选一
    always @(posedge clk) begin
        mem_q <= mem[addr];
    end

    assign data = sel_dl ? mem_q : rom_data;

endmodule
