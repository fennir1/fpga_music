`timescale 1ns/1ps
// ============================================================================
// bt_key_table.v -- 12 个触摸键的音高表（可运行时修改）
//
// 背景：现在 12 个键的音高是 touch_note_mapper 里 generate 出来的常数，
// 综合时就固定成 60..71（C4..B4），改不了。这个模块把同一份数据变成
// 可写的寄存器堆，于是手机发 KEY,idx,pitch 就能重新排布键位。
//
// 复位值 = 60..71，和原来的硬编码完全一致 —— 所以 top.v 里接不接都行，
// 接上了在没人改表时行为也一模一样。这是刻意的：蓝牙挂了也照样能弹。
//
// 接口：
//   wr_en/wr_idx/wr_pitch  写一个键位（越界写自动忽略）
//   notes                  12 槽 × 7 位，直接并到 note_merge 的 key_notes
//   modified               有人写过就置 1；top.v 可以用它决定要不要覆盖
//                          touch_note_mapper 的输出
//
// 没有读口 —— notes 本身就是全表，KEYS 回读直接用这个总线。
// ============================================================================
module bt_key_table (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        wr_en,
    input  wire [3:0]  wr_idx,      // 0..11，12 及以上忽略
    input  wire [6:0]  wr_pitch,    // 0..127

    output wire [83:0] notes,       // 每槽 7 位，槽 0 在低位
    output reg         modified     // 复位后未被修改过则为 0
);

    localparam integer KEYS      = 12;
    localparam integer BASE_NOTE = 60;   // C4

    reg [6:0] tbl [0:KEYS-1];
    integer   i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // 复位成 60..71，与 touch_note_mapper 的常量映射等价
            for (i = 0; i < KEYS; i = i + 1) begin
                tbl[i] <= BASE_NOTE[6:0] + i[6:0];
            end
            modified <= 1'b0;
        end else if (wr_en && wr_idx < 4'd12) begin
            tbl[wr_idx] <= wr_pitch;
            modified    <= 1'b1;
        end
    end

    // 把 12 个小寄存器平铺成一条 84 位总线
    genvar gi;
    generate
        for (gi = 0; gi < KEYS; gi = gi + 1) begin : g_slot
            assign notes[gi*7 +: 7] = tbl[gi];
        end
    endgenerate

endmodule
