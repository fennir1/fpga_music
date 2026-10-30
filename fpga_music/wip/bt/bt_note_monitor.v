`timescale 1ns/1ps
// ============================================================================
// bt_note_monitor.v -- 把 12 个槽的起音/收音回显给手机
//
// 手机要画琴键动画，就得知道"哪个键什么时候按下、多大力、什么时候松开"。
// 这个模块盯着合并后的 12 槽接口（note_merge 的输出），把每个边沿变成
// 一条上行消息：
//
//   起音   K,<音高>,<力度>,<毫秒时间戳>
//   收音   KO,<音高>,<毫秒时间戳>
//
// 时间戳是上电后的毫秒计数，手机端用两条消息的差算时长，模块自己不用记。
//
// 为什么要排队：
//   弹和弦的时候 4 个键同一拍起音，但串口一条消息要 1.3 ms。
//   所以每个键各有自己的"待发"标志 —— 一个键的事不会被别的键挤掉。
//   极端情况下同一个键在 1.3 ms 内连按两下，前一次会被后一次覆盖，
//   对动画来说看不出来，不值得为此再堆一个 FIFO。
//
// 握手：req 是电平，保持到上层回 ack（消息已经交给组包器）。
//       用单拍脉冲的话，组包器正忙时这条消息就永久丢了。
// ============================================================================
module bt_note_monitor #(
    parameter integer CLK_HZ = 50_000_000
)(
    input  wire        clk,
    input  wire        rst_n,

    // 12 槽合并后的接口
    input  wire [11:0] on,          // 起音，单拍脉冲
    input  wire [11:0] off,         // 收音，单拍脉冲
    input  wire [83:0] notes,       // 每槽 7 位音高
    input  wire [83:0] vels,        // 每槽 7 位力度

    // 上行请求
    output wire        req,
    output reg  [3:0]  msg,
    output reg  [23:0] n0,
    output reg  [23:0] n1,
    output reg  [23:0] n2,
    input  wire        ack
);

    // 和 bt_uplink_fmt 里的消息编号一致
    localparam [3:0] M_K  = 4'd6;     // "K,pitch,vel,ms"
    localparam [3:0] M_KO = 4'd7;     // "KO,pitch,ms"

    localparam integer KEYS = 12;

    // ------------------------------------------------------------------
    // 毫秒计数：给消息打时间戳
    // ------------------------------------------------------------------
    localparam integer MS_DIV = CLK_HZ / 1000;

    reg [15:0] div_cnt;
    reg [23:0] ms_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            div_cnt <= 16'd0;
            ms_cnt  <= 24'd0;
        end else if (div_cnt == MS_DIV - 1) begin
            div_cnt <= 16'd0;
            ms_cnt  <= ms_cnt + 24'd1;
        end else begin
            div_cnt <= div_cnt + 16'd1;
        end
    end

    // ------------------------------------------------------------------
    // 每个键的待发事件
    // ------------------------------------------------------------------
    reg [11:0] p_on;        // 有待发的起音
    reg [11:0] p_off;       // 有待发的收音
    reg [6:0]  q_note [0:KEYS-1];
    reg [6:0]  q_vel  [0:KEYS-1];

    reg        staged;      // 一条消息已经拼好，等 ack
    reg [3:0]  cur_k;       // 这条消息属于哪个键

    // 正在被 ack 收走的那个键，本拍不再参与挑选，
    // 否则会在同一拍里把它重新排一遍，发出重复消息
    wire [11:0] ack_mask = (ack && staged) ? (12'b1 << cur_k) : 12'b0;
    wire [11:0] pend     = (p_on | p_off) & ~ack_mask;

    // 挑最低位的那个键。不用轮询也不会饿死：4 声部最多 4 个键同时变，
    // 一个键每秒按不了 700 次。
    integer j;
    reg        found;
    reg [3:0]  sel;
    always @(*) begin
        found = 1'b0;
        sel   = 4'd0;
        for (j = KEYS - 1; j >= 0; j = j - 1) begin
            if (pend[j]) begin
                found = 1'b1;
                sel   = j;
            end
        end
    end

    // 拼消息时不能只看寄存器：同一个键可能这一拍既收音又重按（换音重复触发）。
    // 这时以"新按下的"为准，用 on[sel] / notes[sel] 的当拍值，别看 q_note。
    wire        sel_on   = p_on[sel] | on[sel];
    wire [6:0]  sel_note = on[sel] ? notes[sel*7 +: 7] : q_note[sel];
    wire [6:0]  sel_vel  = on[sel] ? vels[sel*7 +: 7]  : q_vel[sel];

    assign req = staged;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            p_on   <= 12'd0;
            p_off  <= 12'd0;
            staged <= 1'b0;
            cur_k  <= 4'd0;
            msg    <= M_K;
            n0     <= 24'd0;
            n1     <= 24'd0;
            n2     <= 24'd0;
        end else begin
            // ack 到了就把这条消息收走
            if (ack && staged) begin
                staged <= 1'b0;
                if (msg == M_K) p_on[cur_k]  <= 1'b0;
                else            p_off[cur_k] <= 1'b0;
            end

            // 采集新边沿。放在 ack 之后，这样同一拍里新按下的键不会被误清掉
            for (j = 0; j < KEYS; j = j + 1) begin
                if (on[j]) begin
                    p_on[j]   <= 1'b1;
                    q_note[j] <= notes[j*7 +: 7];
                    q_vel[j]  <= vels[j*7 +: 7];
                end
                if (off[j]) begin
                    p_off[j] <= 1'b1;
                end
            end

            // 手上没消息就拼一条
            if (!staged && found) begin
                staged <= 1'b1;
                cur_k  <= sel;
                if (sel_on) begin
                    msg <= M_K;
                    n0  <= {17'd0, sel_note};
                    // 协议里的 vel 是 0..31：槽接口上是 7 位，右移两位再发。
                    // 音序器那边 seq_vels = {5 位力度, 2'b00}，移回去正好还原。
                    n1  <= {19'd0, sel_vel[6:2]};
                    n2  <= ms_cnt;
                end else begin
                    msg <= M_KO;
                    n0  <= {17'd0, q_note[sel]};
                    n1  <= ms_cnt;
                    n2  <= 24'd0;
                end
            end
        end
    end

endmodule
