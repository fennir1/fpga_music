`timescale 1ns/1ps
// ============================================================================
// key_onset_velocity_bank.v -- 12 路按键的起音力度捕获，并输出"延迟门"。
//
// 为什么门要延迟：引擎每个音频帧都直接把 velocity 当增益用
// （shared_instrument_engine.v:352），如果先用默认力度发声、2 ms 后再改，
// 会听到一次音量跳变。onset_velocity_capture 的设计本来就是"等捕获窗口
// 结束再放行门"，本模块把 12 路拼在一起，接到声部分配器前面。
//
// 输入：
//   key_gate_in / key_on_in  <- touch_note_mapper 的 note_gate / note_on
//   pressure_*               <- pressure_adc_driver 的 velocity / valid / updated
//                               单路传感器时，把同一组信号复制到所有位即可。
//
// 输出：
//   key_gate_out / key_on_out / event_valid / key_velocities -> music_voice_allocator
//   注意 event_valid 必须替换原来的 key_event_valid：分配器按它整批采样
//   门和力度，晚一拍数据就对不上。
//
// 时序代价：每个音的发声时刻推迟一个捕获窗口（默认 2 ms）。
// 暂时没有压力传感器时，用 CAPTURE_CYCLES=1、PRE_CAPTURE_CYCLES=0 例化，
// 行为与现在一致（所有音力度 96，只多 1 拍延迟）。
// ============================================================================
module key_onset_velocity_bank #(
    parameter integer KEYS               = 12,
    parameter integer CLK_HZ             = 50_000_000,
    parameter integer CAPTURE_CYCLES     = CLK_HZ / 500,  // 2 ms
    parameter integer PRE_CAPTURE_CYCLES = CLK_HZ / 500,  // 2 ms
    parameter [6:0]   DEFAULT_VELOCITY   = 7'd96,
    parameter [6:0]   MIN_VELOCITY       = 7'd1
)(
    input  wire               clk,
    input  wire               rst_n,

    // 原始触摸门与按下脉冲（保持/单拍）
    input  wire [KEYS-1:0]    key_gate_in,
    input  wire [KEYS-1:0]    key_on_in,

    // 每键一路压力流
    input  wire [KEYS*7-1:0]  pressure_value,
    input  wire [KEYS-1:0]    pressure_valid,
    input  wire [KEYS-1:0]    pressure_updated,

    // 给分配器
    output wire [KEYS-1:0]    key_gate_out,
    output wire [KEYS-1:0]    key_on_out,
    output wire               event_valid,
    output wire [KEYS*7-1:0]  key_velocities,

    // 调试
    output wire [KEYS-1:0]    capture_busy,
    output wire [KEYS-1:0]    fallback_used,
    output wire [KEYS*8-1:0] captured_samples,
    output wire [KEYS-1:0] zero_peak
);
    wire [KEYS-1:0] velocity_valid;
    wire [KEYS-1:0] capture_done;
    wire [KEYS-1:0] capture_cancelled;

    genvar key_index;
    generate
        for (key_index = 0; key_index < KEYS; key_index = key_index + 1) begin : g_key
            onset_velocity_capture #(
                .CLK_HZ(CLK_HZ),
                .CAPTURE_CYCLES(CAPTURE_CYCLES),
                .PRE_CAPTURE_CYCLES(PRE_CAPTURE_CYCLES),
                .DEFAULT_VELOCITY(DEFAULT_VELOCITY),
                .MIN_VELOCITY(MIN_VELOCITY)
            ) u_capture (
                .clk(clk), .rst_n(rst_n),
                .note_gate_in(key_gate_in[key_index]),
                .note_trigger_in(key_on_in[key_index]),
                .pressure_value(pressure_value[key_index*7 +: 7]),
                .pressure_valid(pressure_valid[key_index]),
                .pressure_updated(pressure_updated[key_index]),
                .note_gate_out(key_gate_out[key_index]),
                .note_trigger_out(key_on_out[key_index]),
                .note_velocity(key_velocities[key_index*7 +: 7]),
                .note_velocity_valid(velocity_valid[key_index]),
                .capture_busy(capture_busy[key_index]),
                .capture_done(capture_done[key_index]),
                .capture_cancelled(capture_cancelled[key_index]),
                .fallback_used(fallback_used[key_index]),
                .captured_samples(captured_samples[key_index*8 +:8]),
                .zero_peak(zero_peak[key_index])
            );
        end
    endgenerate

    // 分配器在 event_valid 那一拍整批锁存。门和按下脉冲都是寄存器输出，
    // 所以事件用组合逻辑跟随即可：提交那一拍 key_on_out 还在高电平，
    // 松开那一拍门已经变低，两边的数据都是当前值。
    reg [KEYS-1:0] gate_q;
    wire [KEYS-1:0] gate_edge = key_gate_out ^ gate_q;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) gate_q <= {KEYS{1'b0}};
        else        gate_q <= key_gate_out;
    end

    assign event_valid = (|key_on_out) | (|gate_edge);

`ifndef SYNTHESIS
    initial begin
        if (KEYS < 1)            $fatal(1, "KEYS must be at least 1");
        if (CAPTURE_CYCLES < 1)  $fatal(1, "CAPTURE_CYCLES must be at least 1");
        if (PRE_CAPTURE_CYCLES < 0) $fatal(1, "PRE_CAPTURE_CYCLES must be >= 0");
    end
`endif
endmodule


