`timescale 1ns/1ps
// ============================================================================
// bt_top.v -- 蓝牙 + 脱机演奏，一整块
//
// 把下面这些串成一条链：
//
//   手机 ─串口─> uart_rx ─> bt_line_buf ─> bt_cmd_parse ─┬─> bt_song_writer ─> 下载槽 RAM
//                                                        └─> bt_cmd_apply  ─> 播放控制 / 键位表 / 音色…
//
//   下载槽 RAM ─> sequencer_core ─┬─> 12 槽音符输出（给 note_merge）
//                                 └─> tick/曲终   ─> bt_status_snapshot ─┐
//   触摸键（外部合并好的）──────────────────────────────> bt_note_monitor ─┤
//   控制应答 ─────────────────────────────────────────────────────────────┤
//   下载应答 ─────────────────────────────────────────────────────────────┤
//                                                            bt_up_arb <─┘
//                                                                │
//                                                          bt_uplink_fmt
//                                                                │
//                                                          bt_tx_arb ─> bt_tx
//
// 对外只暴露"和原来音序器一样的那束输出"，所以 top.v 里把它当
// sequencer_core 用就行，另外多接两样：蓝牙串口的两个引脚、
// 触摸键那一路合并后的槽信号（用来回传 K/KO）。
//
// 关于 bt_tx_arb 的 s1：仲裁已经挪到消息级（bt_up_arb），字节级的
// 优先级用不上了，这里只把它当 valid/ready → start 的适配器用，
// s1 接 0。留着是因为它已经测过，删掉反而要另写一段。
// ============================================================================
module bt_top #(
    parameter integer CLK_HZ          = 50_000_000,
    parameter integer BAUD            = 115200,
    parameter integer BASE_NOTE       = 60,
    parameter integer STATE_PERIOD_MS = 500
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_ce,       // 48 kHz 单拍，音序器的时基

    // ---- 蓝牙串口（HC-05）----
    input  wire        bt_rx,           // AB21  <- 模块 TXD
    output wire        bt_tx,           // AB22  -> 模块 RXD

    // ---- 本地选曲按键（song_control 的三根输出；不用就全接 0）----
    input  wire [3:0]  ext_song_sel,
    input  wire        ext_auto_play,
    input  wire        ext_restart,

    // ---- 触摸键那一路（已合并好的 12 槽；不用就全接 0）----
    input wire [11:0] physical_on,
    input wire [2:0] physical_pad_on,
    input wire [83:0] effective_key_notes, physical_velocities,
    input wire test_mode,
    output wire [1:0] performance_mode,
    output wire game_running,
    output wire [11:0] guide_mask,
    output wire [3:0] guide_next_key,
    output wire [7:0] remote_gate, remote_on, remote_off,
    output wire [55:0] remote_notes, remote_velocities,
    output wire signed [15:0] drum_sample,
    output wire drum_valid,
    input  wire [11:0] ext_on,
    input  wire [11:0] ext_off,
    input  wire [83:0] ext_notes,
    input  wire [83:0] ext_vels,

    // ---- 12 槽输出，和原 sequencer_core 同形 ----
    output wire [11:0] seq_gate,
    output wire [11:0] seq_on,
    output wire [11:0] seq_off,
    output wire [83:0] seq_notes,
    output wire [83:0] seq_vels,

    // ---- 播放状态（LED 指引 / LCD 用）----
    output wire [3:0]  song_sel,
    output wire        run,
    output wire [15:0] tick_pos,
    output wire [5:0]  beat_pos,
    output wire        song_end,

    // ---- 键位表（并到 touch_note_mapper 那一层）----
    output wire [83:0] key_notes,
    output wire        key_table_modified,

    // ---- 音色 / 音量 / 八度 / 效果 / 颤音 / 测试 / LED 指引 ----
    // 都是一拍脉冲 + 数值，由对应模块自己实现"最后动的赢"
    output wire        t_set,  output wire [2:0]       t_val,
    output wire        v_set,  output wire [6:0]       v_val,
    output wire        o_set,  output wire signed [3:0] o_val,
    output wire        f_set,  output wire [1:0]       f_val,
    output wire        b_set,  output wire             b_val,
    output wire        m_set,  output wire             m_val,
    output wire        l_set,  output wire             l_val
);

    // ==================================================================
    // 串口收
    // ==================================================================
    wire [7:0] rx_data;
    wire       rx_valid;

    uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_rx (
        .clk(clk), .rst_n(rst_n), .rx(bt_rx),
        .rx_valid(rx_valid), .rx_data(rx_data)
    );

    // ---- 攒行 ----
    wire [7:0] lb_rd_data;
    wire       line_valid;
    wire [6:0] line_len;
    wire       line_overrun;
    wire [5:0] lb_rd_addr;          // 解析器自己驱动读地址

    bt_line_buf u_line (
        .clk(clk), .rst_n(rst_n),
        .byte_data(rx_data), .byte_valid(rx_valid),
        .rd_addr(lb_rd_addr), .rd_data(lb_rd_data),
        .line_valid(line_valid), .line_len(line_len), .overrun(line_overrun)
    );

    // 超长的一行不送去解析（内容已经被截断了，解析出来是垃圾），
    // 只让 bt_cmd_apply 回一条 ERR,4
    wire line_start = line_valid && !line_overrun;
    wire line_ovf   = line_valid &&  line_overrun;

    // ---- 解析 ----
    wire [31:0] cmd_code;
    wire signed [15:0] a0, a1, a2, a3;
    wire [2:0]  arg_cnt;
    wire        parse_ok;
    wire        cmd_valid;

    bt_cmd_parse u_parse (
        .clk(clk), .rst_n(rst_n),
        .start(line_start), .len(line_len),
        .rd_addr(lb_rd_addr), .rd_data(lb_rd_data),
        .cmd_code(cmd_code),
        .a0(a0), .a1(a1), .a2(a2), .a3(a3),
        .arg_cnt(arg_cnt), .ok(parse_ok), .done(cmd_valid)
    );

    // ==================================================================
    // 命令分发：下载四条给 writer，其余给 apply
    // ==================================================================
    wire        wr_en;
    wire [7:0]  wr_addr;
    wire [35:0] wr_data;
    wire        dl_valid;
    wire [7:0]  dl_events;
    wire [15:0] dl_fpt;
    wire [15:0] dl_length;

    wire        wr_req;
    wire [3:0]  wr_msg;
    wire [23:0] wr_n0;
    wire        wr_ack;

    wire feature_claim, feature_ready, feature_valid, feature_busy, feature_tx_ready;
    wire [7:0] feature_data;
    wire load_begin, load_commit;
    wire blocked_cmd = (game_running && (cmd_code==32'h4B455900 || cmd_code==32'h4F000000 ||
        cmd_code==32'h53420000 || cmd_code==32'h45000000 || cmd_code==32'h53450000 || cmd_code==32'h53410000)) ||
        ((game_running || performance_mode!=0) && (cmd_code==32'h53000000 || (cmd_code==32'h4D000000 && a0!=0)));
    feature_hub u_features (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce), .test_mode(test_mode),
        .cmd_valid(cmd_valid), .parse_ok(parse_ok), .cmd_code(cmd_code), .arg_count(arg_cnt),
        .a0(a0), .a1(a1), .a2(a2), .a3(a3), .cmd_claim(feature_claim), .cmd_ready(feature_ready),
        .physical_on(physical_on), .physical_pad_on(physical_pad_on), .effective_key_notes(effective_key_notes), .physical_velocities(physical_velocities),
        .load_begin(load_begin), .load_write(wr_en), .load_commit(load_commit),
        .load_count(a0[7:0]), .load_fpt(a1[15:0]), .load_addr(wr_addr),
        .load_start(wr_data[35:20]), .load_duration(wr_data[19:12]), .load_pitch(wr_data[11:5]),
        .custom_valid(), .load_error(), .performance_mode(performance_mode),
        .game_running(game_running), .game_finished(), .guide_mask(guide_mask), .guide_next_key(guide_next_key),
        .guide_ticks_to_target(), .guide_beat(), .game_hit(), .game_wrong(), .game_miss(),
        .remote_gate(remote_gate), .remote_on(remote_on), .remote_off(remote_off),
        .remote_notes(remote_notes), .remote_velocities(remote_velocities), .remote_timed_out(),
        .drum_sample(drum_sample), .drum_valid(drum_valid), .drum_active(),
        .tx_ready(feature_tx_ready), .tx_valid(feature_valid), .tx_data(feature_data), .tx_busy(feature_busy)
    );
    bt_song_writer u_writer (
        .clk(clk), .rst_n(rst_n),
        .cmd_valid(cmd_valid && !feature_claim && !blocked_cmd), .cmd_code(cmd_code),
        .a0(a0), .a1(a1), .a2(a2), .a3(a3),
        .arg_cnt(arg_cnt), .ok(parse_ok),
        .load_begin(load_begin), .load_commit(load_commit),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_data(wr_data),
        .dl_valid(dl_valid), .dl_events(dl_events),
        .dl_fpt(dl_fpt), .dl_length(dl_length),
        .reply_req(wr_req), .reply_msg(wr_msg), .reply_n0(wr_n0),
        .reply_ack(wr_ack)
    );

    wire [3:0]  song_sel_w;
    wire        run_w;
    wire        restart_w;

    wire        kt_wr_en;
    wire [3:0]  kt_idx;
    wire [6:0]  kt_pitch;
    wire [83:0] kt_notes_w;

    wire        ap_req;
    wire [3:0]  ap_msg;
    wire [23:0] ap_n0;
    wire        ap_ack;

    bt_cmd_apply u_apply (
        .clk(clk), .rst_n(rst_n),
        .cmd_valid(cmd_valid && !feature_claim), .blocked_cmd(blocked_cmd), .song_end(song_end), .cmd_code(cmd_code),
        .a0(a0), .a1(a1),
        .ok(parse_ok), .arg_cnt(arg_cnt),
        .ovf_pulse(line_ovf),
        .song_sel(song_sel_w), .run(run_w), .restart(restart_w),
        .ext_song_sel(ext_song_sel), .ext_auto_play(ext_auto_play),
        .ext_restart(ext_restart),
        .dl_valid(dl_valid),
        .kt_wr_en(kt_wr_en), .kt_idx(kt_idx), .kt_pitch(kt_pitch),
        .kt_notes(kt_notes_w),
        .t_set(t_set), .t_val(t_val),
        .v_set(v_set), .v_val(v_val),
        .o_set(o_set), .o_val(o_val),
        .f_set(f_set), .f_val(f_val),
        .b_set(b_set), .b_val(b_val),
        .m_set(m_set), .m_val(m_val),
        .l_set(l_set), .l_val(l_val),
        .reply_req(ap_req), .reply_msg(ap_msg), .reply_n0(ap_n0),
        .reply_ack(ap_ack)
    );

    // ---- 键位表 ----
    bt_key_table u_keytab (
        .clk(clk), .rst_n(rst_n),
        .wr_en(kt_wr_en), .wr_idx(kt_idx), .wr_pitch(kt_pitch),
        .notes(kt_notes_w), .modified(key_table_modified)
    );
    assign key_notes = kt_notes_w;

    // ==================================================================
    // 音序器：曲库换成带下载槽的版本
    // ==================================================================
    // 注意：这里必须用 src/sequencer/sequencer_core.v（带 USE_BT_RAM 和下载写口），
    // 不是别处同名但只有内置 ROM 的那份。两个同名模块不能同时进综合文件表。
    wire        core_run = run_w && !game_running && performance_mode==0 && !test_mode;
    wire [11:0] core_gate, core_on, core_off;
    wire [83:0] core_notes, core_vels;
    wire [15:0] core_tick;
    wire [5:0]  core_beat;
    wire        core_end;

    // 曲目号 4、5 的 [1:0] 正好是 2'b00、2'b01，直接当 poly ROM 的槽号用，
    // 不需要再减一次。0-3 和下载槽 8 仍然走下面那个旧播放器。
    wire poly_sel = (song_sel_w == 4'd4) || (song_sel_w == 4'd5);

    sequencer_core #(.BASE_NOTE(BASE_NOTE), .USE_BT_RAM(1)) u_seq (
        .clk(clk), .rst_n(rst_n),
        .sample_ce(sample_ce),
        .song_sel(song_sel_w),
        .run(core_run && !poly_sel),
        .restart(restart_w),
        .loop_en(1'b0),                 // 协议里没有循环命令，先关掉
        .dl_wr_en(wr_en), .dl_wr_addr(wr_addr), .dl_wr_data(wr_data),
        .dl_valid(dl_valid), .dl_events(dl_events),
        .dl_fpt(dl_fpt), .dl_length(dl_length),
        .seq_gate(core_gate), .seq_on(core_on), .seq_off(core_off),
        .seq_notes(core_notes), .seq_vels(core_vels),
        .tick_pos(core_tick), .beat_pos(core_beat),
        .ticks_to_next(), .next_key0(), .next_key1(),
        .next_note0(), .next_note1(),
        .next_octave0(), .next_octave1(),
        .cur_note(), .cur_octave(),
        .note_active(), .song_end(core_end)
    );

    // ==================================================================
    // 复杂曲：多声部播放器（song_sel 4 / 5）
    // ==================================================================
    wire [11:0] poly_gate, poly_on, poly_off;
    wire [83:0] poly_notes, poly_vels;
    wire [11:0] poly_guide_mask;
    wire [15:0] poly_tick;
    wire [5:0]  poly_beat;
    wire [15:0] poly_ticks_to_next;
    wire [3:0]  poly_next_key0, poly_next_key1;
    wire [15:0] poly_active_count;
    wire        poly_end;

    poly_sequencer u_poly (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .song_sel(song_sel_w[1:0]),
        .run(core_run && poly_sel),
        .restart(restart_w),
        .loop_en(1'b0),
        .seq_gate(poly_gate), .seq_on(poly_on), .seq_off(poly_off),
        .seq_notes(poly_notes), .seq_vels(poly_vels),
        .guide_mask(poly_guide_mask),
        .tick_pos(poly_tick), .beat_pos(poly_beat),
        .ticks_to_next(poly_ticks_to_next),
        .next_key0(poly_next_key0), .next_key1(poly_next_key1),
        .active_count(poly_active_count), .song_end(poly_end)
    );

    // 两路输出同形，按曲目号二选一。切曲时 restart 会同时打到两边，
    // 被切掉的那一路当场把 gate 清掉，所以不会留下没人管的响音。
    assign seq_gate  = poly_sel ? poly_gate  : core_gate;
    assign seq_on    = poly_sel ? poly_on    : core_on;
    assign seq_off   = poly_sel ? poly_off   : core_off;
    assign seq_notes = poly_sel ? poly_notes : core_notes;
    assign seq_vels  = poly_sel ? poly_vels  : core_vels;
    assign tick_pos  = poly_sel ? poly_tick  : core_tick;
    assign beat_pos  = poly_sel ? poly_beat  : core_beat;
    assign song_end  = poly_sel ? poly_end   : core_end;

    assign song_sel = song_sel_w;
    assign run      = core_run;

    // ==================================================================
    // 演奏回显：触摸键那一路 + 音序器输出，合起来上报
    // ==================================================================
    // restart（换曲、按停止）会把 seq_gate 直接拉低，却不产生 seq_off 脉冲，
    // 手机上的琴键就会一直亮着。这里补一路"门限下降沿"，和显式的 seq_off
    // 一起送进回显。正常收音时两者差一拍先后到，但回显模块是按键存待发
    // 标志的，两拍之内会合并到同一个标志上，不会报两次。
    reg [11:0] seq_gate_d;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) seq_gate_d <= 12'd0;
        else        seq_gate_d <= seq_gate;
    end
    wire [11:0] gate_fall = seq_gate_d & ~seq_gate;

    wire [11:0] mon_on = ext_on;
    wire [11:0] mon_off = ext_off;
    wire [83:0] mon_notes;
    wire [83:0] mon_vels;

    // 谁这一拍起音就用谁的音高：触摸键和音序器同一键撞在一起时，
    // 触摸键优先（人手上的动作比回放更该被记下来）
    genvar gk;
    generate
        for (gk = 0; gk < 12; gk = gk + 1) begin : g_mon
            assign mon_notes[gk*7 +: 7] =
                ext_notes[gk*7 +: 7];
            assign mon_vels[gk*7 +: 7] =
                ext_vels[gk*7 +: 7];
        end
    endgenerate

    wire        nm_req;
    wire [3:0]  nm_msg;
    wire [23:0] nm_n0, nm_n1, nm_n2;
    wire        nm_ack;

    bt_note_monitor #(.CLK_HZ(CLK_HZ)) u_mon (
        .clk(clk), .rst_n(rst_n),
        .on(mon_on), .off(mon_off), .notes(mon_notes), .vels(mon_vels),
        .req(nm_req), .msg(nm_msg),
        .n0(nm_n0), .n1(nm_n1), .n2(nm_n2), .ack(nm_ack)
    );

    // ---- 周期状态 ----
    wire        st_req;
    wire [3:0]  st_msg;
    wire [23:0] st_n0, st_n1, st_n2;
    wire        st_ack;

    bt_status_snapshot #(
        .CLK_HZ(CLK_HZ), .PERIOD_MS(STATE_PERIOD_MS)
    ) u_state (
        .clk(clk), .rst_n(rst_n),
        .tick_pos(tick_pos), .song_sel(song_sel_w), .run(run_w),
        .req(st_req), .msg(st_msg),
        .n0(st_n0), .n1(st_n1), .n2(st_n2), .ack(st_ack)
    );

    // ==================================================================
    // 上行：仲裁 → 组包 → 串口发
    // ==================================================================
    wire [3:0] up_req = {st_req, nm_req, wr_req, ap_req};
    wire [3:0] up_ack;
    wire [1:0] up_sel;
    wire       fmt_req;
    wire       fmt_done;

    bt_up_arb #(.N(4)) u_arb (
        .clk(clk), .rst_n(rst_n),
        .src_req(up_req), .src_ack(up_ack), .sel(up_sel),
        .fmt_req(fmt_req), .fmt_done(fmt_done)
    );

    assign ap_ack = up_ack[0];
    assign wr_ack = up_ack[1];
    assign nm_ack = up_ack[2];
    assign st_ack = up_ack[3];

    // 按仲裁结果做数据 mux。sel 从发起请求一直保持到 ack，期间不动，
    // 所以组包器采到的数据和它对应的源是一致的。
    reg [3:0]  u_msg;
    reg [23:0] u_n0, u_n1, u_n2;
    reg [83:0] u_keys;

    always @(*) begin
        case (up_sel)
        2'd0: begin
            u_msg = ap_msg; u_n0 = ap_n0; u_n1 = 24'd0; u_n2 = 24'd0;
            u_keys = kt_notes_w;        // KEY? 的回读数据走这里
        end
        2'd1: begin
            u_msg = wr_msg; u_n0 = wr_n0; u_n1 = 24'd0; u_n2 = 24'd0;
            u_keys = 84'd0;
        end
        2'd2: begin
            u_msg = nm_msg; u_n0 = nm_n0; u_n1 = nm_n1; u_n2 = nm_n2;
            u_keys = 84'd0;
        end
        default: begin
            u_msg = st_msg; u_n0 = st_n0; u_n1 = st_n1; u_n2 = st_n2;
            u_keys = 84'd0;
        end
        endcase
    end

    wire       fmt_valid;
    wire [7:0] fmt_data;
    wire       fmt_ready;
    wire       fmt_busy;

    bt_uplink_fmt u_fmt (
        .clk(clk), .rst_n(rst_n),
        .req(fmt_req), .msg(u_msg), .n0(u_n0), .n1(u_n1), .n2(u_n2),
        .keys(u_keys),
        .out_valid(fmt_valid), .out_data(fmt_data), .out_ready(fmt_ready),
        .busy(fmt_busy), .done(fmt_done)
    );

    // ---- 字节流 → uart_tx 的 start 脉冲 ----
    // s1 不用（消息级仲裁已经做完了），接 0。
    wire s1_ready_unused;
    wire mux_valid, mux_busy; wire [7:0] mux_data; wire mux_ready;
    feature_tx_mux u_feature_mux (
        .clk(clk), .rst_n(rst_n),
        .old_valid(fmt_valid), .old_data(fmt_data), .old_busy(fmt_busy), .old_ready(fmt_ready),
        .feature_valid(feature_valid), .feature_data(feature_data), .feature_busy(feature_busy), .feature_ready(feature_tx_ready),
        .out_valid(mux_valid), .out_data(mux_data), .out_busy(mux_busy), .out_ready(mux_ready)
    );

    bt_tx_arb #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_txa (
        .clk(clk), .rst_n(rst_n),
        .s0_valid(mux_valid), .s0_data(mux_data),
        .s0_busy(mux_busy), .s0_ready(mux_ready),
        .s1_valid(1'b0), .s1_data(8'd0),
        .s1_busy(1'b0),  .s1_ready(s1_ready_unused),
        .tx(bt_tx)
    );

endmodule
