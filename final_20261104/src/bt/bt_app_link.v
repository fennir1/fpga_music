`timescale 1ns/1ps
// UART App control and status for the project's existing player.
module bt_app_link #(
    parameter integer CLK_HZ = 50000000,
    parameter integer BAUD = 9600,
    parameter integer BASE_NOTE = 60,
    parameter integer STATE_PERIOD_MS = 500,
    parameter integer REMOTE_DRUM_ENABLE = 0,
    parameter integer AUTOPLAY_CONTROL_ENABLE = 0,
    parameter [3:0] LAST_BUILTIN_SONG = 4'd3
)(
    input wire clk, rst_n, audio_rst_n, sample_ce,
    input wire bt_rx,
    output wire bt_tx,

    // Read-only status from the existing playback controller.
    input wire playback_running,
    input wire [3:0] playback_song,
    input wire [15:0] playback_tick,

    // Physical input to the game and drum pads, before any playback merge.
    input wire [11:0] physical_on,
    input wire [83:0] effective_key_notes, physical_velocities,

    // Existing allocator inputs, after any playback merge.
    input wire original_valid,
    input wire [11:0] original_gate, original_on,
    input wire [83:0] original_notes, original_velocities,

    // Only route these to the allocator when REMOTE_DRUM_ENABLE is enabled.
    output wire event_valid,
    output wire [11:0] key_gate, key_on,
    output wire [83:0] key_notes, key_velocities,

    // Optional drum audio path, inserted at the existing vibrato input.
    input wire signed [15:0] music_sample,
    input wire music_valid,
    output wire signed [15:0] audio_sample,
    output wire audio_valid,

    output wire [83:0] key_table_notes,
    output wire key_table_modified,
    output wire t_set, v_set, o_set, f_set,
    output wire [2:0] t_val,
    output wire [6:0] v_val,
    output wire signed [3:0] o_val,
    output wire [1:0] f_val,
    output reg bt_vibrato, test_mode, guide_enable,
    output wire game_running,
    output wire [11:0] guide_mask,
    output wire [3:0] guide_next_key,
    output wire [15:0] guide_ticks_to_target,
    output wire [5:0] guide_beat,

    // 板上跟弹模式入口（F19 长按）与跟弹页要的曲谱进度。
    input  wire local_game_start, local_game_stop,
    output wire [7:0] game_index, game_count,
    output wire [1:0] game_song_id,
    output wire [6:0] game_target_pitch,
    output wire [15:0] game_target_start,
    output wire [7:0] game_target_duration,

    // Apply the run/song payload only on this one-clock command pulse.
    output wire playback_set,
    output wire playback_run,
    output wire [3:0] playback_select,
    output wire playback_inhibit,

    // ---- 下载槽写口与头部：转给 autoplay_player 里的下载音序器 ----
    output wire        dl_wr_en,
    output wire [7:0]  dl_wr_addr,
    output wire [35:0] dl_wr_data,
    output wire        dl_valid,
    output wire [7:0]  dl_events,
    output wire [15:0] dl_fpt,

    // ---- 新增参数设置 ----
    output wire        br_set, output wire [6:0] br_val,
    output wire        wd_set, output wire [6:0] wd_val,
    output wire        pb_set, output wire [6:0] pb_val,
    output wire        fxb_set, output wire fxb_val,

    // ---- 参数回读：有效值 + 来源（0=实体 1=蓝牙 2=系统）----
    input wire [2:0]        cur_timbre,      input wire [1:0] cur_timbre_src,
    input wire [6:0]        cur_volume,      input wire [1:0] cur_volume_src,
    input wire signed [3:0] cur_octave,      input wire [1:0] cur_octave_src,
    input wire [1:0]        cur_effect,      input wire [1:0] cur_effect_src,
    input wire              cur_vibrato,     input wire [1:0] cur_vibrato_src,
    input wire [6:0]        cur_brightness,  input wire [1:0] cur_brightness_src,
    input wire [6:0]        cur_wet,         input wire [1:0] cur_wet_src,
    input wire [6:0]        cur_bend,        input wire [1:0] cur_bend_src,
    input wire              cur_bypass,      input wire [1:0] cur_bypass_src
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

    // 下载槽头部与写口（原来这四根是悬空的）
    wire        w_dl_valid;
    wire [7:0]  w_dl_events;
    wire [15:0] w_dl_fpt, w_dl_length;

    assign dl_wr_en   = wr_en;
    assign dl_wr_addr = wr_addr;
    assign dl_wr_data = wr_data;
    assign dl_valid   = w_dl_valid;
    assign dl_events  = w_dl_events;
    assign dl_fpt     = w_dl_fpt;

    wire        wr_req;
    wire [3:0]  wr_msg;
    wire [23:0] wr_n0;
    wire        wr_ack;

    wire feature_claim, feature_valid, feature_busy, feature_tx_ready;
    wire [7:0] feature_data;
    wire load_begin, load_commit;
    localparam [31:0] CMD_SONG = 32'h53000000, CMD_STOP = 32'h58000000;
    wire playback_cmd = (cmd_code == CMD_SONG) || (cmd_code == CMD_STOP);
    wire game_restricted_cmd = game_running &&
        (cmd_code == 32'h4B455900 || cmd_code == 32'h4F000000 ||
         cmd_code == 32'h53420000 || cmd_code == 32'h45000000 ||
         cmd_code == 32'h53450000 || cmd_code == 32'h53410000);
    wire [1:0] performance_mode;
    assign playback_inhibit = game_running || test_mode || performance_mode != 2'd0;
    wire playback_blocked = playback_cmd &&
        ((AUTOPLAY_CONTROL_ENABLE == 0) || !audio_rst_n ||
         ((cmd_code == CMD_SONG) && playback_inhibit));
    wire blocked_cmd = playback_blocked || game_restricted_cmd ||
        ((game_running || performance_mode != 0) && cmd_code == 32'h4D000000 && a0 != 0);
    wire [7:0] remote_gate, remote_on, remote_off;
    wire [55:0] remote_notes, remote_velocities;
    wire signed [15:0] drum_sample;
    wire drum_valid;

    feature_hub #(.REMOTE_DRUM_ENABLE(REMOTE_DRUM_ENABLE)) u_features (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce), .test_mode(test_mode),
        .playback_running(playback_running),
        .cmd_valid(cmd_valid), .parse_ok(parse_ok), .cmd_code(cmd_code), .arg_count(arg_cnt),
        .a0(a0), .a1(a1), .a2(a2), .a3(a3), .cmd_claim(feature_claim), .cmd_ready(),
        .physical_on(physical_on), .physical_pad_on(physical_on[2:0]), .effective_key_notes(effective_key_notes), .physical_velocities(physical_velocities),
        .load_begin(load_begin), .load_write(wr_en), .load_commit(load_commit),
        .load_count(a0[7:0]), .load_fpt(a1[15:0]), .load_addr(wr_addr),
        .load_start(wr_data[35:20]), .load_duration(wr_data[19:12]), .load_pitch(wr_data[11:5]),
        .custom_valid(), .load_error(), .performance_mode(performance_mode),
        .game_running(game_running), .game_finished(), .guide_mask(guide_mask), .guide_next_key(guide_next_key),
        .guide_ticks_to_target(guide_ticks_to_target), .guide_beat(guide_beat), .game_hit(), .game_wrong(), .game_miss(),
        .local_game_start(local_game_start), .local_game_stop(local_game_stop),
        .game_index(game_index), .game_count(game_count), .game_song_id(game_song_id),
        .game_target_pitch(game_target_pitch), .game_target_start(game_target_start),
        .game_target_duration(game_target_duration),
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
        .dl_valid(w_dl_valid), .dl_events(w_dl_events), .dl_fpt(w_dl_fpt),
        .dl_length(w_dl_length),
        .reply_req(wr_req), .reply_msg(wr_msg), .reply_n0(wr_n0),
        .reply_ack(wr_ack)
    );

    wire        kt_wr_en;
    wire [3:0]  kt_idx;
    wire [6:0]  kt_pitch;
    wire [83:0] kt_notes_w;

    wire        ap_req;
    wire [3:0]  ap_msg;
    wire [23:0] ap_n0;
    wire        ap_ack;

    wire b_set, b_val, m_set, m_val, l_set, l_val;
    reg [1:0] guide_src, test_src;

    // GET 回读
    wire       get_set;
    wire [3:0] get_id;
    reg        get_pending;
    reg [3:0]  get_id_lat;
    reg [23:0] get_val_lat, get_src_lat;
    wire       get_req = get_pending;
    wire       get_ack;
    reg [23:0] get_value, get_src;

    wire [3:0] apply_select;
    wire       apply_run, apply_set;

    bt_cmd_apply #(.LAST_BUILTIN_SONG(LAST_BUILTIN_SONG)) u_apply (
        .clk(clk), .rst_n(rst_n),
        .cmd_valid(cmd_valid && !feature_claim), .blocked_cmd(blocked_cmd), .song_end(1'b0), .cmd_code(cmd_code),
        .a0(a0), .a1(a1),
        .ok(parse_ok), .arg_cnt(arg_cnt),
        .test_mode(test_mode),
        .ovf_pulse(line_ovf),
        .song_sel(apply_select), .run(apply_run), .restart(apply_set),
        .local_song_next(1'b0), .local_play_toggle(1'b0),
        .dl_valid(w_dl_valid),
        .kt_wr_en(kt_wr_en), .kt_idx(kt_idx), .kt_pitch(kt_pitch),
        .kt_notes(kt_notes_w),
        .t_set(t_set), .t_val(t_val),
        .v_set(v_set), .v_val(v_val),
        .o_set(o_set), .o_val(o_val),
        .f_set(f_set), .f_val(f_val),
        .b_set(b_set), .b_val(b_val),
        .m_set(m_set), .m_val(m_val),
        .l_set(l_set), .l_val(l_val),
        .br_set(br_set), .br_val(br_val),
        .wd_set(wd_set), .wd_val(wd_val),
        .pb_set(pb_set), .pb_val(pb_val),
        .fxb_set(fxb_set), .fxb_val(fxb_val),
        .get_set(get_set), .get_id(get_id),
        .reply_req(ap_req), .reply_msg(ap_msg), .reply_n0(ap_n0),
        .reply_ack(ap_ack)
    );

    // SB 到达的那一拍先停播放，避免音序器一边读旧 RAM 一边被覆盖。
    // 只打一拍：下载失败/中断后不会永久锁住播放，用户可以继续弹内置曲。
    // 用命令本身而不是会话上升沿，掉线后会话标志卡住也不会漏掉下一次 SB。
    wire dl_stop_cmd = cmd_valid && (cmd_code == 32'h53420000) &&
                       !feature_claim && !blocked_cmd;

    assign playback_select = apply_select;
    assign playback_run    = apply_run & ~dl_stop_cmd;
    assign playback_set    = apply_set | dl_stop_cmd;

    // ---- GET 回读值：控制仲裁/模式覆盖后的有效设定值 ----
    always @(*) begin
        get_value = 24'd0;
        get_src   = 24'd0;
        case (get_id)
        4'd0:  begin get_value = {21'd0, cur_timbre};     get_src = {22'd0, cur_timbre_src};     end
        4'd1:  begin get_value = {17'd0, cur_volume};     get_src = {22'd0, cur_volume_src};     end
        4'd2:  begin get_value = {20'd0, (cur_octave + 4'sd2)}; get_src = {22'd0, cur_octave_src}; end
        4'd3:  begin get_value = {22'd0, cur_effect};     get_src = {22'd0, cur_effect_src};     end
        4'd4:  begin get_value = {23'd0, cur_vibrato};    get_src = {22'd0, cur_vibrato_src};    end
        4'd5:  begin get_value = {23'd0, guide_enable};   get_src = {22'd0, guide_src};          end
        4'd6:  begin get_value = {23'd0, test_mode};      get_src = {22'd0, test_src};           end
        4'd7:  begin get_value = {17'd0, cur_brightness}; get_src = {22'd0, cur_brightness_src}; end
        4'd8:  begin get_value = {17'd0, cur_wet};        get_src = {22'd0, cur_wet_src};        end
        4'd9:  begin get_value = {17'd0, cur_bend};       get_src = {22'd0, cur_bend_src};       end
        4'd10: begin get_value = {23'd0, cur_bypass};     get_src = {22'd0, cur_bypass_src};     end
        default: ;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            get_pending <= 1'b0; get_id_lat <= 4'd0;
            get_val_lat <= 24'd0; get_src_lat <= 24'd0;
        end else begin
            if (get_set) begin
                get_id_lat  <= get_id;
                get_val_lat <= get_value;
                get_src_lat <= get_src;
                get_pending <= 1'b1;
            end else if (get_ack) begin
                get_pending <= 1'b0;
            end
        end
    end

    // ---- 键位表 ----
    bt_key_table #(.BASE_NOTE(BASE_NOTE)) u_keytab (
        .clk(clk), .rst_n(rst_n),
        .wr_en(kt_wr_en), .wr_idx(kt_idx), .wr_pitch(kt_pitch),
        .notes(kt_notes_w), .modified(key_table_modified)
    );
    assign key_table_notes = kt_notes_w;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bt_vibrato <= 1'b0;
            test_mode <= 1'b0;
            guide_enable <= 1'b1;
            guide_src <= 2'd2;
            test_src  <= 2'd2;
        end else begin
            if (b_set) bt_vibrato <= b_val;
            if (m_set) begin test_mode <= m_val; test_src <= 2'd1; end
            if (l_set) begin guide_enable <= l_val; guide_src <= 2'd1; end
        end
    end

    generate if (REMOTE_DRUM_ENABLE != 0) begin : g_performance
        wire drum_mode = (performance_mode == 2'd2);
        reg previous_drum_mode, drum_audio_frame;
        always @(posedge clk or negedge audio_rst_n) begin
            if (!audio_rst_n) begin
                previous_drum_mode <= 1'b0;
                drum_audio_frame <= 1'b0;
            end else begin
                previous_drum_mode <= drum_mode;
                if (sample_ce)
                    drum_audio_frame <= drum_mode;
            end
        end

        performance_router u_router (
            .clk(clk), .rst_n(audio_rst_n), .remote_select(performance_mode == 2'd1),
            .original_valid(original_valid || (previous_drum_mode != drum_mode)),
            .original_gate(drum_mode ? 12'd0 : original_gate),
            .original_on(drum_mode ? 12'd0 : (previous_drum_mode ? original_gate : original_on)),
            .original_notes(original_notes), .original_velocities(original_velocities),
            .remote_gate(remote_gate), .remote_on(remote_on), .remote_off(remote_off),
            .remote_notes(remote_notes), .remote_velocities(remote_velocities),
            .event_valid(event_valid), .key_gate(key_gate), .key_on(key_on),
            .key_notes(key_notes), .key_velocities(key_velocities), .event_overflow()
        );
        assign audio_sample = drum_audio_frame ? drum_sample : music_sample;
        assign audio_valid = drum_audio_frame ? drum_valid : music_valid;
    end else begin : g_monitor_only
        assign event_valid = original_valid;
        assign key_gate = original_gate;
        assign key_on = original_on;
        assign key_notes = original_notes;
        assign key_velocities = original_velocities;
        assign audio_sample = music_sample;
        assign audio_valid = music_valid;
    end endgenerate

    // Upstream monitor observes the resulting note stream, with no feedback path.
    reg [11:0] previous_gate;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) previous_gate <= 12'd0;
        else        previous_gate <= key_gate;
    end
    wire        nm_req;
    wire [3:0]  nm_msg;
    wire [23:0] nm_n0, nm_n1, nm_n2;
    wire        nm_ack;

    bt_note_monitor #(.CLK_HZ(CLK_HZ)) u_mon (
        .clk(clk), .rst_n(rst_n),
        .on(event_valid ? key_on : 12'd0), .off(previous_gate & ~key_gate),
        .notes(key_notes), .vels(key_velocities),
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
        .tick_pos(playback_tick), .song_sel(playback_song), .run(playback_running),
        .req(st_req), .msg(st_msg),
        .n0(st_n0), .n1(st_n1), .n2(st_n2), .ack(st_ack)
    );

    // ==================================================================
    // 上行：仲裁 → 组包 → 串口发
    // ==================================================================
    wire [4:0] up_req = {get_req, st_req, nm_req, wr_req, ap_req};
    wire [4:0] up_ack;
    wire [2:0] up_sel;
    wire       fmt_req;
    wire       fmt_done;

    bt_up_arb #(.N(5)) u_arb (
        .clk(clk), .rst_n(rst_n),
        .src_req(up_req), .src_ack(up_ack), .sel(up_sel),
        .fmt_req(fmt_req), .fmt_done(fmt_done)
    );

    assign ap_ack = up_ack[0];
    assign wr_ack = up_ack[1];
    assign nm_ack = up_ack[2];
    assign st_ack = up_ack[3];
    assign get_ack = up_ack[4];

    // 按仲裁结果做数据 mux。sel 从发起请求一直保持到 ack，期间不动，
    // 所以组包器采到的数据和它对应的源是一致的。
    reg [3:0]  u_msg;
    reg [23:0] u_n0, u_n1, u_n2;
    reg [83:0] u_keys;

    always @(*) begin
        case (up_sel)
        3'd0: begin
            u_msg = ap_msg; u_n0 = ap_n0; u_n1 = 24'd0; u_n2 = 24'd0;
            u_keys = kt_notes_w;        // KEY? 的回读数据走这里
        end
        3'd1: begin
            u_msg = wr_msg; u_n0 = wr_n0; u_n1 = 24'd0; u_n2 = 24'd0;
            u_keys = 84'd0;
        end
        3'd2: begin
            u_msg = nm_msg; u_n0 = nm_n0; u_n1 = nm_n1; u_n2 = nm_n2;
            u_keys = 84'd0;
        end
        3'd3: begin
            u_msg = st_msg; u_n0 = st_n0; u_n1 = st_n1; u_n2 = st_n2;
            u_keys = 84'd0;
        end
        default: begin
            // M_VAL = 10: "VAL,id,value,src"
            u_msg = 4'd10; u_n0 = {20'd0, get_id_lat};
            u_n1 = get_val_lat; u_n2 = get_src_lat;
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
