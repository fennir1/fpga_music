`timescale 1ns/1ps
// ============================================================================
// bt_song_writer.v -- 歌曲下载事务
//
// 三段式协议：
//   手机 → 板   SB,<事件数>,<frames_per_tick>   开始下载
//   手机 → 板   E,<起始tick>,<时长tick>,<音高>,<力度>   × 事件数
//   手机 → 板   SE                              下载结束
//   手机 → 板   SA                              中途放弃
//
// 为什么要有 SB / SE 这一对：
//   蓝牙会断（锁屏、走远、信号抖）。没有 END 的话板子不知道少了几条，
//   用户按播放会听到"前面正常、到某处突然没声"，还以为板子坏了。
//   有了 BEGIN/END，数量对不上就直接整首作废，回一条 ERR 给手机。
//
// 作废靠 dl_valid 一个标志位，不需要备份 RAM：
//   SB 到达时先把 dl_valid 清零，接下来的写入会覆盖旧内容；
//   只有 SE 且数量完全对上才重新置 1。
//   bt_song_info 看到 dl_valid==0 就报告 0 个事件，音序器不会去读半首歌。
//
// 事件字格式（和 tools/song2rom.py 生成的一致）：
//   [35:20] 起始 tick   [19:12] 时长 tick   [11:5] 音高   [4:0] 力度
//
// 注意：a0 是有符号 16 位，所以起始 tick 上限是 32767（约 682 拍）。
//       App 端要保证事件按起始 tick 从小到大排列，音序器是按顺序取的。
// ============================================================================
module bt_song_writer #(
    parameter integer MAX_EVENTS = 256
)(
    input  wire        clk,
    input  wire        rst_n,

    // ---- 来自 bt_cmd_parse（done 那一拍数据有效）----
    input  wire        cmd_valid,
    input  wire [31:0] cmd_code,
    input  wire signed [15:0] a0,
    input  wire signed [15:0] a1,
    input  wire signed [15:0] a2,
    input  wire signed [15:0] a3,
    input  wire [2:0]  arg_cnt,
    input  wire        ok,

    // ---- 写口 → bt_song_ram ----
    output reg load_begin, load_commit,
    output reg         wr_en,
    output reg  [7:0]  wr_addr,
    output reg  [35:0] wr_data,

    // ---- 头部 → bt_song_info ----
    output reg         dl_valid,
    output reg  [7:0]  dl_events,
    output reg  [15:0] dl_fpt,
    output reg  [15:0] dl_length,

    // ---- 回包 → bt_uplink_fmt ----
    // reply_req 是电平：有回包就保持高，直到上层把它交给组包器后回一个 ack。
    // 用单拍脉冲不行 —— 组包器正在发上一条时脉冲会被直接丢掉。
    output wire        reply_req,
    output reg  [3:0]  reply_msg,
    output reg  [23:0] reply_n0,
    input  wire        reply_ack
);

    // ------------------------------------------------------------------
    // 命令字。bt_cmd_parse 把命令字左对齐到 32 位，所以 "E" 是 0x45_000000。
    // ------------------------------------------------------------------
    localparam [31:0] C_E  = 32'h4500_0000;   // "E"
    localparam [31:0] C_SB = 32'h5342_0000;   // "SB"
    localparam [31:0] C_SE = 32'h5345_0000;   // "SE"
    localparam [31:0] C_SA = 32'h5341_0000;   // "SA"

    // 一次下载最多能声明多少条事件。
    // RAM 有 MAX_EVENTS 个槽，但 expected / count / dl_events 都是 8 位：
    // 声明 256 会被截成 0，SB 收下了，第一条 E 反而立刻撞上 count >= expected。
    // 所以会话上限取 MAX_EVENTS-1，且不超过 255。
    localparam integer MAX_DL = (MAX_EVENTS - 1 < 255) ? (MAX_EVENTS - 1) : 255;

    // 和 bt_uplink_fmt 里的消息编号保持一致
    localparam [3:0] M_OK   = 4'd0,
                     M_RDY  = 4'd2,
                     M_ERR  = 4'd3,
                     M_DONE = 4'd4;

    // 错误码，App 端照这张表翻译成人话
    localparam [23:0] ERR_RANGE = 24'd1;   // 数值越界
    localparam [23:0] ERR_ARGS  = 24'd2;   // 参数个数不对
    localparam [23:0] ERR_COUNT = 24'd4;   // 事件数和 SB 声明的不一致
    localparam [23:0] ERR_FULL  = 24'd5;   // 超过容量 / 发多了
    localparam [23:0] ERR_NOCTX = 24'd6;   // 没收到 SB 就发 E / SE

    // ------------------------------------------------------------------
    // 会话状态
    // ------------------------------------------------------------------
    reg        ctx;          // 会话进行中
    reg [7:0]  expected;     // SB 声明的条数
    reg [7:0]  count;        // 实际收到的条数
    reg [15:0] fpt_r;        // 本次下载的速度
    reg [15:0] max_end;      // 最大的"起始+时长"，当作曲子总长交给 LCD

    // Mirror the scheduler's lowest-free-slot allocation while receiving.
    // This keeps over-capacity/polyphonic files from becoming a valid score.
    reg [15:0] last_start;
    reg [15:0] download_slot_end [0:11];
    integer slot_i, clear_i;
    reg download_has_slot;
    reg [3:0] download_free_slot;
    always @* begin
        download_has_slot=0; download_free_slot=0;
        for(slot_i=11;slot_i>=0;slot_i=slot_i-1)
            if(download_slot_end[slot_i]<=a0[15:0]) begin
                download_has_slot=1; download_free_slot=slot_i[3:0];
            end
    end

    // 本条事件的结束时刻，用来更新 max_end
    wire [16:0] ev_end = {1'b0, a0[15:0]} + {9'd0, a1[7:0]};

    // E 的四个参数逐个查范围，越界的整条丢弃
    wire e_ok = (a0 >= 16'sd1)     && (a1 >= 16'sd1) && (a1 <= 16'sd255) &&
                (a2 >= 16'sd0)     && (a2 <= 16'sd127) &&
                (a3 >= 16'sd1)     && (a3 <= 16'sd31);

    reg reply_pend;
    assign reply_req = reply_pend;

    task reply(input [3:0] m, input [23:0] n);
        begin
            reply_pend <= 1'b1;
            reply_msg  <= m;
            reply_n0   <= n;
        end
    endtask

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            load_begin <= 0; load_commit <= 0;
            wr_en     <= 1'b0;
            wr_addr   <= 8'd0;
            wr_data   <= 36'd0;
            dl_valid  <= 1'b0;
            dl_events <= 8'd0;
            dl_fpt    <= 16'd500;
            dl_length <= 16'd0;
            reply_pend <= 1'b0;
            reply_msg  <= M_OK;
            reply_n0   <= 24'd0;
            ctx       <= 1'b0;
            expected  <= 8'd0;
            count     <= 8'd0;
            fpt_r     <= 16'd500;
            max_end   <= 16'd0;
            last_start <= 0;
            for(clear_i=0;clear_i<12;clear_i=clear_i+1) download_slot_end[clear_i]<=0;
        end else begin
            // wr_en 默认是单拍脉冲，下面需要的时候再抬起来
            wr_en <= 1'b0; load_begin <= 0; load_commit <= 0;
            // 回包被上层取走后清掉。放在 case 之前，这样同一拍里
            // 新产生的回包能覆盖掉这条清零（非阻塞赋值后者胜）
            if (reply_ack) reply_pend <= 1'b0;

            if (cmd_valid && ok) begin
                case (cmd_code)

                // ======================================================
                // SB,<事件数>,<frames_per_tick>
                // ======================================================
                C_SB: begin
                    if (arg_cnt != 3'd2) begin
                        reply(M_ERR, ERR_ARGS);
                    end else if (a0 < 16'sd1 || a0 > MAX_DL) begin
                        reply(M_ERR, ERR_FULL);          // 一首歌装不下这么多
                    end else if (a1 < 16'sd1) begin
                        reply(M_ERR, ERR_RANGE);         // 速度不能是 0
                    end else begin
                        load_begin <= 1;
                        ctx      <= 1'b1;
                        expected <= a0[7:0];
                        fpt_r    <= a1[15:0];
                        count    <= 8'd0;
                        max_end  <= 16'd0;
                        last_start <= 0;
                        for(clear_i=0;clear_i<12;clear_i=clear_i+1) download_slot_end[clear_i]<=0;
                        // 立刻作废旧的那首：后面的写入马上就要盖掉它的内容
                        dl_valid <= 1'b0;
                        // 回 RDY 而不是 OK：手机看到 RDY 才开始发事件，
                        // 和协议第 3.2 节的语义对齐
                        reply(M_RDY, 24'd0);
                    end
                end

                // ======================================================
                // E,<起始tick>,<时长tick>,<音高>,<力度>
                // ======================================================
                C_E: begin
                    if (!ctx) begin
                        reply(M_ERR, ERR_NOCTX);
                    end else if (arg_cnt != 3'd4) begin
                        reply(M_ERR, ERR_ARGS);
                    end else if (!e_ok || a0[15:0]<last_start) begin
                        reply(M_ERR, ERR_RANGE);
                    end else if (count >= expected || !download_has_slot) begin
                        reply(M_ERR, ERR_FULL);          // 比声明的还多
                    end else begin
                        wr_en   <= 1'b1;
                        wr_addr <= count;
                        wr_data <= {a0[15:0], a1[7:0], a2[6:0], a3[4:0]};
                        count   <= count + 8'd1;
                        last_start <= a0[15:0];
                        download_slot_end[download_free_slot] <= ev_end[15:0];
                        if (ev_end > {1'b0, max_end}) max_end <= ev_end[15:0];
                        // 成功收一条不回包：185 条全回会把上行塞满，
                        // 手机只要等最后的 DONE 就够了
                    end
                end

                // ======================================================
                // SE -- 收尾，数量对得上才真正生效
                // ======================================================
                C_SE: begin
                    if (!ctx) begin
                        reply(M_ERR, ERR_NOCTX);
                    end else if (arg_cnt != 3'd0) begin
                        reply(M_ERR, ERR_ARGS);
                    end else if (count != expected) begin
                        // 掉线重连后少了几条，或手机端多发了
                        dl_valid <= 1'b0;
                        ctx      <= 1'b0;
                        reply(M_ERR, ERR_COUNT);
                    end else begin
                        load_commit <= 1;
                        dl_valid  <= 1'b1;
                        dl_events <= count;
                        dl_fpt    <= fpt_r;
                        dl_length <= max_end;
                        ctx       <= 1'b0;
                        reply(M_DONE, {16'd0, count});
                    end
                end

                // ======================================================
                // SA -- 用户中途取消
                // ======================================================
                C_SA: begin
                    ctx      <= 1'b0;
                    dl_valid <= 1'b0;
                    reply(M_OK, 24'd0);
                end

                // 其它命令不归这里管，什么都不做
                default: ;

                endcase
            end
        end
    end

endmodule
