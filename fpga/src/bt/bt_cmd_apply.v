`timescale 1ns/1ps
// ============================================================================
// bt_cmd_apply.v -- 控制命令分发
//
// bt_cmd_parse 只负责把一行拆成「命令字 + 参数」，不管命令本身；这个模块
// 才认识 PING / T / V / O / F / B / M / L / S / X / KEY / KEY? / VER，
// 以及兼容手机参数页的 BR / WD / PB / FXB / GET。
// 下载那四条（SB / E / SE / SA）归 bt_song_writer，两边命令字不重叠。
//
// 设计边界：本模块**不保存**音色、音量这些参数，只打出单拍脉冲和对应数值。
//   timbre_sel / master_volume / octave_offset 的真值源在它们各自的模块里，
//   由那几个模块实现"最后动的赢"仲裁（见 bt_protocol.md 5.3）。
//   这样不会出现"外面一个寄存器、里面一个状态"两份不同步的问题。
//
// 唯一自己保存状态的是 song_sel / run —— 因为音序器本来就需要有人驱动。
// 本地按键的选曲和启停脉冲和蓝牙命令同样是
// 最后动的赢：谁的变化在后，就用谁的。
//
// 错误码（全协议统一，和 bt_song_writer 用同一张表）：
//   1 数值越界   2 参数个数不对/语法错   3 状态不对
//   4 事件数不符  5 容量不足   6 没有下载会话
//
// 下载进行中不拒绝控制命令（协议文档原本要求回 ERR,3）。
// 理由：一个卡住的下载不该让整个板子失去响应，而控制命令也影响不到
// 下载槽的写入。少一条状态判断，也少一个卡死的地方。
// ============================================================================
module bt_cmd_apply #(
    parameter [3:0] LAST_BUILTIN_SONG = 4'd3
) (
    input  wire        clk,
    input  wire        rst_n,

    // ---- 来自 bt_cmd_parse（done 那一拍数据有效）----
    input wire blocked_cmd, song_end,
    input  wire        cmd_valid,
    input  wire [31:0] cmd_code,
    input  wire signed [15:0] a0,
    input  wire signed [15:0] a1,
    input  wire        ok,
    input  wire [2:0]  arg_cnt,
    input  wire        test_mode,      // 测试模式：锁定会改变频谱的参数

    // 一整行超长（bt_line_buf 报的），拉一拍 → 回 ERR,4
    input  wire        ovf_pulse,

    // ---- 播放控制 → sequencer_core ----
    output reg  [3:0]  song_sel,
    output reg         run,
    output reg         restart,        // 单拍

    // ---- 本地按键（song_control 的三个输出，可选）----
    input  wire        local_song_next,
    input  wire        local_play_toggle,

    // 下载槽是否可用：S,8 的前提
    input  wire        dl_valid,

    // ---- 键位表 → bt_key_table ----
    output reg         kt_wr_en,
    output reg  [3:0]  kt_idx,
    output reg  [6:0]  kt_pitch,
    input  wire [83:0] kt_notes,

    // ---- 音色 / 音量 / 八度 / 效果 / 颤音 / 测试模式 / LED 指引 ----
    output reg         t_set,  output reg [2:0]       t_val,
    output reg         v_set,  output reg [6:0]       v_val,
    output reg         o_set,  output reg signed [3:0] o_val,
    output reg         f_set,  output reg [1:0]       f_val,
    output reg         b_set,  output reg             b_val,
    output reg         m_set,  output reg             m_val,
    output reg         l_set,  output reg             l_val,

    // ---- 新增：亮度 / 湿干 / 弯音 / 旁路 / 参数回读 ----
    output reg         br_set, output reg [6:0]       br_val,
    output reg         wd_set, output reg [6:0]       wd_val,
    output reg         pb_set, output reg [6:0]       pb_val,
    output reg         fxb_set, output reg            fxb_val,
    output reg         get_set, output reg [3:0]      get_id,

    // ---- 回包 → bt_up_arb ----
    output wire        reply_req,
    output reg  [3:0]  reply_msg,
    output reg  [23:0] reply_n0,
    input  wire        reply_ack
);

    // ---- 命令字（bt_cmd_parse 输出的是左对齐 32 位）----
    localparam [31:0] C_PING = 32'h50494E47;   // "PING"
    localparam [31:0] C_T    = 32'h54000000;   // "T"
    localparam [31:0] C_V    = 32'h56000000;   // "V"
    localparam [31:0] C_O    = 32'h4F000000;   // "O"
    localparam [31:0] C_F    = 32'h46000000;   // "F"
    localparam [31:0] C_B    = 32'h42000000;   // "B"
    localparam [31:0] C_M    = 32'h4D000000;   // "M"
    localparam [31:0] C_L    = 32'h4C000000;   // "L"
    localparam [31:0] C_S    = 32'h53000000;   // "S"
    localparam [31:0] C_X    = 32'h58000000;   // "X"
    localparam [31:0] C_KEY  = 32'h4B455900;   // "KEY"
    localparam [31:0] C_KEYQ = 32'h4B45593F;   // "KEY?"
    localparam [31:0] C_VER  = 32'h56455200;   // "VER"
    localparam [31:0] C_BR   = 32'h42520000;   // "BR"
    localparam [31:0] C_WD   = 32'h57440000;   // "WD"
    localparam [31:0] C_PB   = 32'h50420000;   // "PB"
    localparam [31:0] C_FXB  = 32'h46584200;   // "FXB"
    localparam [31:0] C_GET  = 32'h47455400;   // "GET"

    // 下载四条：由 bt_song_writer 处理，这里必须显式忽略 ——
    // 漏掉的话会掉进 default 分支，变成"writer 回 RDY、这里同时回 ERR,2"
    localparam [31:0] C_E    = 32'h45000000;   // "E"
    localparam [31:0] C_SB   = 32'h53420000;   // "SB"
    localparam [31:0] C_SE   = 32'h53450000;   // "SE"
    localparam [31:0] C_SA   = 32'h53410000;   // "SA"

    // ---- 消息编号，和 bt_uplink_fmt 一致 ----
    localparam [3:0] M_OK   = 4'd0,
                     M_PONG = 4'd1,
                     M_ERR  = 4'd3,
                     M_KEYS = 4'd5,
                     M_VER  = 4'd8;

    // ---- 错误码，和 bt_song_writer 同一张表 ----
    localparam [23:0] ERR_RANGE = 24'd1;   // 数值越界
    localparam [23:0] ERR_ARGS  = 24'd2;   // 参数个数 / 语法
    localparam [23:0] ERR_STATE = 24'd3;   // 状态不对
    localparam [23:0] ERR_OVF   = 24'd4;   // 单行超过 64 字节

    // ------------------------------------------------------------------
    // 回包：电平保持到 ack，和 bt_song_writer 完全一样
    // ------------------------------------------------------------------
    reg reply_pend;
    assign reply_req = reply_pend;

    task reply(input [3:0] m, input [23:0] n);
        begin
            reply_pend <= 1'b1;
            reply_msg  <= m;
            reply_n0   <= n;
        end
    endtask

    // ------------------------------------------------------------------
    // 本地按键的变化检测：用来做"最后动的赢"
    // ------------------------------------------------------------------

    // 参数个数是否是 1（T/V/O/F/B/M/L/S 都是单参数命令）
    wire one_arg = (arg_cnt == 3'd1);

    // 各命令的取值范围。写成 wire 是为了让 case 分支里只有"动作"，好读。
    wire t_ok = one_arg && (((a0 >= 16'sd0) && (a0 <= 16'sd5)) || (a0 == 16'sd7));
    wire v_ok = one_arg && (a0 >= 16'sd0)   && (a0 <= 16'sd127);
    wire o_ok = one_arg && (a0 >= -16'sd2)  && (a0 <= 16'sd2);
    wire f_ok = one_arg && (a0 >= 16'sd0)   && (a0 <= 16'sd3);
    wire b_ok = one_arg && (a0 >= 16'sd0)   && (a0 <= 16'sd1);
    wire m_ok = one_arg && (a0 >= 16'sd0)   && (a0 <= 16'sd1);
    wire l_ok = one_arg && (a0 >= 16'sd0)   && (a0 <= 16'sd1);
    // S,n: built-in song IDs are inclusive; 8 is the download slot.
    wire s_builtin = one_arg && (a0 >= 16'sd0) &&
                     (a0 <= $signed({12'd0, LAST_BUILTIN_SONG}));
    wire s_download= one_arg && (a0 == 16'sd8);
    // KEY,idx,pitch
    wire key_ok = (arg_cnt == 3'd2) && (a0 >= 16'sd0) && (a0 <= 16'sd11) &&
                                       (a1 >= 16'sd0) && (a1 <= 16'sd127);
    wire br_ok  = one_arg && (a0 >= 16'sd0) && (a0 <= 16'sd127);
    wire wd_ok  = one_arg && (a0 >= 16'sd0) && (a0 <= 16'sd127);
    wire pb_ok  = one_arg && (a0 >= 16'sd0) && (a0 <= 16'sd127);
    wire fxb_ok = one_arg && ((a0 == 16'sd0) || (a0 == 16'sd1));
    wire get_ok = one_arg && (a0 >= 16'sd0) && (a0 <= 16'sd10);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            song_sel  <= 4'd0;
            run       <= 1'b0;
            restart   <= 1'b0;
            kt_wr_en  <= 1'b0;
            kt_idx    <= 4'd0;
            kt_pitch  <= 7'd0;
            t_set <= 1'b0; t_val <= 3'd0;
            v_set <= 1'b0; v_val <= 7'd0;
            o_set <= 1'b0; o_val <= 4'sd0;
            f_set <= 1'b0; f_val <= 2'd0;
            b_set <= 1'b0; b_val <= 1'b0;
            m_set <= 1'b0; m_val <= 1'b0;
            l_set <= 1'b0; l_val <= 1'b0;
            br_set <= 1'b0; br_val <= 7'd0;
            wd_set <= 1'b0; wd_val <= 7'd0;
            pb_set <= 1'b0; pb_val <= 7'd64;
            fxb_set <= 1'b0; fxb_val <= 1'b0;
            get_set <= 1'b0; get_id <= 4'd0;
            reply_pend <= 1'b0;
            reply_msg  <= M_OK;
            reply_n0   <= 24'd0;
        end else begin
            // 所有脉冲默认落下
            restart  <= 1'b0;
            kt_wr_en <= 1'b0;
            t_set <= 1'b0; v_set <= 1'b0; o_set <= 1'b0; f_set <= 1'b0;
            b_set <= 1'b0; m_set <= 1'b0; l_set <= 1'b0;
            br_set <= 1'b0; wd_set <= 1'b0; pb_set <= 1'b0;
            fxb_set <= 1'b0; get_set <= 1'b0;

            // 回包被取走。放在命令处理之前，同一拍新产生的回包能盖掉这条清零
            if (reply_ack) reply_pend <= 1'b0;

            if (song_end === 1'b1) run <= 0;
            // 本地按键采样

            // ==========================================================
            // 行超长：整行作废，只回错误码
            // ==========================================================
            if (ovf_pulse) begin
                reply(M_ERR, ERR_OVF);
            end

            // ==========================================================
            // 命令处理
            // ==========================================================
            if (cmd_valid) begin
                if (blocked_cmd === 1'b1) begin
                    reply(M_ERR, ERR_STATE);
                end else if (!ok) begin
                    // 语法错的整行直接拒绝，不管命令字是什么
                    reply(M_ERR, ERR_ARGS);
                end else begin
                    case (cmd_code)

                    C_PING: reply(M_PONG, 24'd0);

                    // ---- 音色：0-5 常规，7 吉他建模；6 是测试音色不开放 ----
                    C_T: if (test_mode) begin
                             reply(M_ERR, ERR_STATE);
                         end else if (t_ok) begin
                             t_val <= a0[2:0];
                             t_set <= 1'b1;
                             reply(M_OK, 24'd0);
                         end else reply(M_ERR, ERR_RANGE);

                    C_V: if (v_ok) begin
                             v_val <= a0[6:0];
                             v_set <= 1'b1;
                             reply(M_OK, 24'd0);
                         end else reply(M_ERR, ERR_RANGE);

                    C_O: if (test_mode) begin
                             reply(M_ERR, ERR_STATE);
                         end else if (o_ok) begin
                             o_val <= a0[3:0];
                             o_set <= 1'b1;
                             reply(M_OK, 24'd0);
                         end else reply(M_ERR, ERR_RANGE);

                    // F,0 = 进入旁路并保留已选效果；F,1..3 = 选效果并取消旁路
                    C_F: if (test_mode) begin
                             reply(M_ERR, ERR_STATE);
                         end else if (f_ok) begin
                             if (a0 == 16'sd0) begin
                                 fxb_val <= 1'b1;
                                 fxb_set <= 1'b1;
                             end else begin
                                 f_val   <= a0[1:0];
                                 f_set   <= 1'b1;
                                 fxb_val <= 1'b0;
                                 fxb_set <= 1'b1;
                             end
                             reply(M_OK, 24'd0);
                         end else reply(M_ERR, ERR_RANGE);

                    C_B: if (test_mode) begin
                             reply(M_ERR, ERR_STATE);
                         end else if (b_ok) begin
                             b_val <= a0[0];
                             b_set <= 1'b1;
                             reply(M_OK, 24'd0);
                         end else reply(M_ERR, ERR_RANGE);

                    C_M: if (m_ok) begin
                             m_val <= a0[0];
                             m_set <= 1'b1;
                             reply(M_OK, 24'd0);
                         end else reply(M_ERR, ERR_RANGE);

                    C_L: if (l_ok) begin
                             l_val <= a0[0];
                             l_set <= 1'b1;
                             reply(M_OK, 24'd0);
                         end else reply(M_ERR, ERR_RANGE);

                    // ---- 新增：亮度 / 湿干 / 弯音 / 旁路 ----
                    C_BR: if (test_mode) begin
                              reply(M_ERR, ERR_STATE);
                          end else if (br_ok) begin
                              br_val <= a0[6:0];
                              br_set <= 1'b1;
                              reply(M_OK, 24'd0);
                          end else reply(M_ERR, ERR_RANGE);

                    C_WD: if (test_mode) begin
                              reply(M_ERR, ERR_STATE);
                          end else if (wd_ok) begin
                              wd_val <= a0[6:0];
                              wd_set <= 1'b1;
                              reply(M_OK, 24'd0);
                          end else reply(M_ERR, ERR_RANGE);

                    C_PB: if (test_mode) begin
                              reply(M_ERR, ERR_STATE);
                          end else if (pb_ok) begin
                              pb_val <= a0[6:0];
                              pb_set <= 1'b1;
                              reply(M_OK, 24'd0);
                          end else reply(M_ERR, ERR_RANGE);

                    C_FXB: if (test_mode) begin
                               reply(M_ERR, ERR_STATE);
                           end else if (fxb_ok) begin
                               fxb_val <= a0[0];
                               fxb_set <= 1'b1;
                               reply(M_OK, 24'd0);
                           end else reply(M_ERR, ERR_RANGE);

                    // GET 本身不在这里回包；bt_app_link 收到 get_set 后发 VAL
                    C_GET: if (get_ok) begin
                               get_id  <= a0[3:0];
                               get_set <= 1'b1;
                           end else reply(M_ERR, ERR_RANGE);

                    // ---- 播放：S,n ----
                    C_S: if (s_builtin) begin
                             song_sel <= a0[3:0];
                             run      <= 1'b1;
                             restart  <= 1'b1;      // 从曲首开始
                             reply(M_OK, 24'd0);
                         end else if (s_download) begin
                             if (dl_valid) begin
                                 song_sel <= 4'd8;
                                 run      <= 1'b1;
                                 restart  <= 1'b1;
                                 reply(M_OK, 24'd0);
                             end else begin
                                 // 下载槽还没下载完，不能放
                                 reply(M_ERR, ERR_STATE);
                             end
                         end else reply(M_ERR, ERR_RANGE);

                    // ---- 停止：X ----
                    // 必须连 restart 一起打：音序器的 run=0 只是停表，
                    // 正在响的音 seq_gate 还挂着，不 restart 就一直嗡嗡响。
                    // 反正 S,n 本来也总是从曲首开始，丢掉位置没有代价。
                    C_X: if (arg_cnt == 3'd0) begin
                             run     <= 1'b0;
                             restart <= 1'b1;
                             reply(M_OK, 24'd0);
                    end else reply(M_ERR, ERR_ARGS);

                    // ---- 键位表 ----
                    C_KEY: if (key_ok) begin
                               kt_idx   <= a0[3:0];
                               kt_pitch <= a1[6:0];
                               kt_wr_en <= 1'b1;
                               reply(M_OK, 24'd0);
                           end else begin
                               reply(M_ERR, ERR_RANGE);
                           end

                    C_KEYQ: reply(M_KEYS, 24'd0);

                    // 版本号；协议以外的小扩展，App 用它确认固件版本
                    C_VER: reply(M_VER, 24'd0);

                    // 下载四条归 bt_song_writer，这里什么都不做
                    C_E, C_SB, C_SE, C_SA: ;

                    // 其它命令字：不认识
                    default: reply(M_ERR, ERR_ARGS);

                    endcase
                end
            end

            // ==========================================================
            // 本地按键：最后动的赢
            //   蓝牙命令在上面，同一拍两者都发生蓝牙优先（实际遇不到）
            // ==========================================================
            if (!cmd_valid) begin
                if (local_song_next) begin
                    song_sel <= song_sel < 4'd3 ? song_sel + 4'd1 : 4'd0;
                    run      <= 1'b1;
                    restart  <= 1'b1;
                end else if (local_play_toggle) begin
                    run     <= !run;
                    restart <= 1'b1;
                end
            end
        end
    end

endmodule

