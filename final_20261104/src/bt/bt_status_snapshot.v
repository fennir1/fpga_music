`timescale 1ns/1ps
// ============================================================================
// bt_status_snapshot.v -- 周期性地把播放器状态告诉手机
//
// 手机那一屏要显示"正在放第几首、放到哪儿了"，但播放状态随时在变，
// 逐变化上报会跟 K/KO 抢带宽。这里改成定时快照：每 PERIOD_MS 发一条
//
//    STATE,<run>,<song>,<tick>
//
//   run   0=停止 1=播放
//   song  当前歌曲槽号 0..3 / 8=下载槽
//   tick  当前拍位置（16 位，48 tick/拍）
//
// 两帧之间手机本地插值动画就行，1 Hz 的画面看不出差别。
//
// 握手：req 是电平，保持到上层回 ack。
//       定时到点但上一条还没走掉时，这个周期直接丢掉 ——
//       状态行是幂等的，少一帧下个周期就补上了。
// ============================================================================
module bt_status_snapshot #(
    parameter integer CLK_HZ    = 50_000_000,
    parameter integer PERIOD_MS = 500
)(
    input  wire        clk,
    input  wire        rst_n,

    // 被观察的播放器状态
    input  wire [15:0] tick_pos,
    input  wire [3:0]  song_sel,
    input  wire        run,

    // 上行请求
    output wire        req,
    output reg  [3:0]  msg,
    output reg  [23:0] n0,
    output reg  [23:0] n1,
    output reg  [23:0] n2,
    input  wire        ack
);

    // 和 bt_uplink_fmt 里的消息编号一致
    localparam [3:0] M_STATE = 4'd9;

    // 一个周期多少拍。50 MHz、500 ms 时是 2500 万，24 位装不下，用 32 位。
    localparam integer DIV = (CLK_HZ / 1000) * PERIOD_MS;

    reg [31:0] cnt;
    reg        tick_flag;       // 定时到点，单拍

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt       <= 32'd0;
            tick_flag <= 1'b0;
        end else if (cnt == DIV - 1) begin
            cnt       <= 32'd0;
            tick_flag <= 1'b1;
        end else begin
            cnt       <= cnt + 32'd1;
            tick_flag <= 1'b0;
        end
    end

    reg staged;

    assign req = staged;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            staged <= 1'b0;
            msg    <= M_STATE;
            n0     <= 24'd0;
            n1     <= 24'd0;
            n2     <= 24'd0;
        end else begin
            // 上层收走就放行；放在拼装之前，同一拍里到点的帧能顶上来
            if (ack) staged <= 1'b0;

            if (tick_flag && !staged) begin
                staged <= 1'b1;
                msg    <= M_STATE;
                n0     <= {23'd0, run};
                n1     <= {20'd0, song_sel};
                n2     <= {8'd0, tick_pos};
            end
        end
    end

endmodule
