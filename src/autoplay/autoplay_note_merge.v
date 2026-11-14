`timescale 1ns/1ps
// ============================================================================
// autoplay_note_merge.v -- 把触摸键和音序器合成一路，送到 music_voice_allocator
//
// 位置：octave_control 之后、allocator 之前。两边接口完全同形（12 槽、
// 每槽 7 位音高/力度、单拍 on 脉冲），所以只是逐键二选一，不进引擎。
//
// 选源规则：
//   - 触摸优先：某个键被手指按住时，该键永远用触摸的音高/力度；
//     音序器同一键上的音被抑制，只在 LED 指引上亮（用户按住时不重复起音）。
//   - 手指按住期间音序器换音：不发声变化，仍是用户弹的音。
//   - 手指松开而音序器该键仍有音（handback）：补一个 on 脉冲，交还音序器。
//   - auto_play=0：音序器整路屏蔽（gate/脉冲都清零），已发声的自动音在
//     下一批释放里结束。
//
// event_valid 语义与 touch_note_mapper 一致：表示"本拍给出一批最新状态"。
// 除了透传触摸那边每 2 ms 一次的批次，音序器的 gate 变化和 on 脉冲也必须
// 产生批次，否则 allocator 收不到松键（它只在批次里重读 gate）。
// ============================================================================
module autoplay_note_merge (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        auto_play,

    input  wire [11:0] key_gate,
    input  wire [11:0] key_on,
    input  wire [83:0] key_notes,
    input  wire [83:0] key_velocities,
    input  wire        key_event_valid,

    input  wire [11:0] seq_gate,
    input  wire [11:0] seq_on,
    input  wire [83:0] seq_notes,
    input  wire [83:0] seq_vels,

    output wire [11:0] mix_gate,
    output wire [11:0] mix_on,
    output wire [83:0] mix_notes,
    output wire [83:0] mix_velocities,
    output wire        mix_event_valid
);
    wire [11:0] seq_mask = {12{auto_play}};
    wire [11:0] seq_gate_eff = seq_gate & seq_mask;
    wire [11:0] seq_on_eff   = seq_on   & seq_mask;

    // 触摸键的松开沿，用来把还按着的自动音交还给音序器
    reg [11:0] key_gate_d;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) key_gate_d <= 12'd0;
        else        key_gate_d <= key_gate;
    end
    wire [11:0] key_fall  = key_gate_d & ~key_gate;
    wire [11:0] handback  = key_fall & seq_gate_eff;

    // 音序器 gate 变化也要触发批次
    reg [11:0] seq_gate_d;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) seq_gate_d <= 12'd0;
        else        seq_gate_d <= seq_gate_eff;
    end

    assign mix_gate = key_gate | seq_gate_eff;
    // 触摸按下永远透传；音序器的起音只在手指没按住该键时接管
    assign mix_on   = key_on | (seq_on_eff & ~key_gate) | handback;

    assign mix_event_valid = key_event_valid | (|mix_on) | (|(seq_gate_eff ^ seq_gate_d));

    // 音高/力度跟着 gate 选源：按住就用触摸的，没按住就用音序器的。
    // 组合选源（不寄存）保证和 mix_on 同拍，allocator 在那拍连同数据一起缓存。
    genvar n;
    generate
        for (n = 0; n < 12; n = n + 1) begin : g_key
            assign mix_notes[n*7 +: 7] =
                key_gate[n] ? key_notes[n*7 +: 7] : seq_notes[n*7 +: 7];
            assign mix_velocities[n*7 +: 7] =
                key_gate[n] ? key_velocities[n*7 +: 7] : seq_vels[n*7 +: 7];
        end
    endgenerate
endmodule

