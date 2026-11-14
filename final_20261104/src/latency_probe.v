`timescale 1ns/1ps
// ============================================================================
// latency_probe.v -- 触摸到 DAC 的延迟测量（单位：sys_clk 周期）
//
// 目的：把"从手指按下到 DAC 收到第一个样本"拆成 4 段，给出可复现的数字，
// 而不是靠感觉判断延迟。测量点与 top.v 的连接：
//
//   touch_on     <- touch_note_mapper.note_on         （物理按下，单拍）
//   capture_on   <- key_onset_velocity_bank.key_on_out（力度捕获结束，单拍）
//   voice_alloc  <- |music_voice_allocator.voice_trigger
//   synth_valid  <- poly_instrument_engine.sample_valid
//   dac_valid    <- audio_gain_stereo.sample_out_valid
//
// 输出的 4 段：
//   lat_capture = capture_on - touch_on    力度捕获窗口（默认 2 ms，最大头）
//   lat_alloc   = voice_alloc - capture_on 声部分配 + FIFO
//   lat_synth   = synth_valid - voice_alloc 合成流水线（含最多一个采样周期）
//   lat_fx      = dac_valid - synth_valid   颤音/铃声混音/效果器/音量（含一个采样周期）
//   lat_total   = dac_valid - touch_on     上面四段之和
//
// 只统计完整走完全程的事件。超时（声部已满、按键被吞、sensor 掉线）的事件
// 直接丢弃，不进入统计，避免把"没有发声"算成"延迟很长"。
// 时间戳一律用自由运行计数器，所以同一拍上多个事件不会互相覆盖：
// 同拍事件的距离按 0 计算。
//
// 超过 20 位的值会被截断（综合时会有 EX3791 截断警告，是预期的），因此
// TIMEOUT_US 必须满足
//   TIMEOUT_US * CLK_HZ / 1e6 < 2^20
// 默认 20 ms，在 50 MHz 下是 1,000,000 周期，安全。
// ============================================================================
module latency_probe #(
    parameter integer CLK_HZ     = 50_000_000,
    parameter integer TIMEOUT_US = 20
)(
    input  wire        clk,
    input  wire        rst_n,

    input  wire [11:0] touch_on,
    input  wire [11:0] capture_on,
    input  wire        voice_alloc,
    input  wire        synth_valid,
    input  wire        dac_valid,

    output reg  [19:0] lat_capture,
    output reg  [19:0] lat_alloc,
    output reg  [19:0] lat_synth,
    output reg  [19:0] lat_fx,
    output reg  [19:0] lat_total,
    output reg  [19:0] lat_min,
    output reg  [19:0] lat_max,
    output reg  [31:0] lat_sum,
    output reg  [15:0] lat_count,
    output reg         lat_valid
);
    localparam [31:0] TIMEOUT_CYCLES = (CLK_HZ / 1000000) * TIMEOUT_US;

    reg [31:0] cyc;
    reg [31:0] stamp_touch, stamp_cap, stamp_alloc, stamp_synth;
    reg [31:0] age;
    reg        armed, got_cap, got_alloc, got_synth, sum_full;

    wire cap_now   = (|capture_on) && !got_cap;
    wire eff_cap   = got_cap || cap_now;
    wire alloc_now = voice_alloc && !got_alloc;
    wire eff_alloc = got_alloc || alloc_now;
    wire synth_now = synth_valid && eff_alloc && !got_synth;
    wire eff_synth = got_synth || synth_now;
    wire dac_now   = dac_valid && eff_synth;

    // 同拍事件（例如分配和第一个样本落在同一拍）用本拍的 cyc 代替旧时间戳，
    // 这样该段距离为 0，而不是把上一拍的值当成已经写入。
    wire [31:0] stamp_cap_eff   = cap_now   ? cyc :
                                  (eff_cap   ? stamp_cap   : stamp_touch);
    wire [31:0] stamp_alloc_eff = alloc_now ? cyc : stamp_alloc;
    wire [31:0] stamp_synth_eff = synth_now ? cyc : stamp_synth;

    wire [31:0] total32 = cyc - stamp_touch;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cyc <= 32'd0;
            stamp_touch <= 32'd0; stamp_cap <= 32'd0;
            stamp_alloc <= 32'd0; stamp_synth <= 32'd0;
            age <= 32'd0;
            armed <= 1'b0; got_cap <= 1'b0; got_alloc <= 1'b0;
            got_synth <= 1'b0; sum_full <= 1'b0;
            lat_capture <= 20'd0; lat_alloc <= 20'd0; lat_synth <= 20'd0;
            lat_fx <= 20'd0; lat_total <= 20'd0;
            lat_min <= 20'hFFFFF; lat_max <= 20'd0;
            lat_sum <= 32'd0; lat_count <= 16'd0; lat_valid <= 1'b0;
        end else begin
            cyc <= cyc + 32'd1;
            lat_valid <= 1'b0;

            if (|touch_on) begin
                // 新的物理按下：重新开始一次测量。同时按多个键时只跟第一个。
                armed <= 1'b1;
                age <= 32'd0;
                got_cap <= 1'b0; got_alloc <= 1'b0; got_synth <= 1'b0;
                stamp_touch <= cyc;
            end else if (armed) begin
                age <= age + 32'd1;

                if (cap_now) begin
                    got_cap <= 1'b1;
                    stamp_cap <= cyc;
                end
                if (alloc_now) begin
                    got_alloc <= 1'b1;
                    stamp_alloc <= cyc;
                    if (!eff_cap) begin
                        // 捕获窗口被绕过（CAPTURE_CYCLES=1 之类），记为 0。
                        got_cap <= 1'b1;
                        stamp_cap <= stamp_touch;
                    end
                end
                if (synth_now) begin
                    got_synth <= 1'b1;
                    stamp_synth <= cyc;
                end

                if (dac_now) begin
                    armed <= 1'b0;
                    lat_valid <= 1'b1;
                    lat_capture <= stamp_cap_eff - stamp_touch;
                    lat_alloc   <= stamp_alloc_eff - stamp_cap_eff;
                    lat_synth   <= stamp_synth_eff - stamp_alloc_eff;
                    lat_fx      <= cyc - stamp_synth_eff;
                    lat_total   <= total32[19:0];
                    if (total32[19:0] < lat_min) lat_min <= total32[19:0];
                    if (total32[19:0] > lat_max) lat_max <= total32[19:0];
                    // 32 位累加器溢出就冻结统计，宁可少算也不给错的平均值。
                    if (!sum_full) begin
                        if (lat_sum + total32 < lat_sum) sum_full <= 1'b1;
                        else begin
                            lat_sum <= lat_sum + total32;
                            lat_count <= lat_count + 16'd1;
                        end
                    end
                end else if (age >= TIMEOUT_CYCLES) begin
                    armed <= 1'b0;
                end
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (TIMEOUT_US * (CLK_HZ / 1000000) >= 1048576)
            $fatal(1, "latency_probe: TIMEOUT_US too large for 20-bit stamps");
    end
`endif
endmodule
