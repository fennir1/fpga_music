`timescale 1ns/1ps
// ============================================================================
// tb_dl_chain.v -- 下载槽链路：bt_song_writer -> bt_dl_player -> 12 槽
//
// 覆盖：
//   1. SB/E/SE 写入四个单音，DONE 数量正确，dl_valid 置位；
//   2. 播放：tick / 槽位 / 音高 / 曲终 / 收音；
//   3. 同一拍两个不同音名（和弦）；
//   4. 第二次下载替换旧曲；
//   5. 只发 SB 不发 SE：dl_valid 保持 0，S,8 被拒绝（ERR,3）。
// sample_ce 每拍拉高，把 48 kHz 压缩成 50 MHz，仿真快 1000 倍。
// ============================================================================
module tb_dl_chain;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg sample_ce = 1'b0;
    always #10 clk = ~clk;
    always @(posedge clk) sample_ce <= 1'b1;

    integer errors = 0;

    // ------------------------------------------------------------------
    // DUT 1: bt_song_writer
    // ------------------------------------------------------------------
    reg         cmd_valid = 1'b0;
    reg  [31:0] cmd_code = 32'd0;
    reg  signed [15:0] a0=0, a1=0, a2=0, a3=0;
    reg  [2:0]  arg_cnt = 3'd0;
    reg         parse_ok = 1'b1;
    wire        wr_en;
    wire [7:0]  wr_addr;
    wire [35:0] wr_data;
    wire        dl_valid;
    wire [7:0]  dl_events;
    wire [15:0] dl_fpt, dl_length;
    wire        wr_req;
    wire [3:0]  wr_msg;
    wire [23:0] wr_n0;
    reg         wr_ack = 1'b0;

    bt_song_writer u_writer (
        .clk(clk), .rst_n(rst_n),
        .cmd_valid(cmd_valid), .cmd_code(cmd_code),
        .a0(a0), .a1(a1), .a2(a2), .a3(a3),
        .arg_cnt(arg_cnt), .ok(parse_ok),
        .load_begin(), .load_commit(),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_data(wr_data),
        .dl_valid(dl_valid), .dl_events(dl_events),
        .dl_fpt(dl_fpt), .dl_length(dl_length),
        .reply_req(wr_req), .reply_msg(wr_msg), .reply_n0(wr_n0),
        .reply_ack(wr_ack)
    );

    // ------------------------------------------------------------------
    // DUT 2: bt_dl_player
    // ------------------------------------------------------------------
    reg         run = 1'b0;
    reg         restart = 1'b0;
    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [11:0] guide_mask;
    wire [15:0] tick_pos, ticks_to_next;
    wire [5:0]  beat_pos;
    wire [3:0]  next_key0, next_key1;
    wire [15:0] active_count;
    wire        song_end;

    bt_dl_player u_player (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .run(run), .restart(restart), .loop_en(1'b0),
        .wr_en(wr_en), .wr_addr(wr_addr), .wr_data(wr_data),
        .dl_valid(dl_valid), .dl_events(dl_events), .dl_fpt(dl_fpt),
        .seq_gate(seq_gate), .seq_on(seq_on), .seq_off(seq_off),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .guide_mask(guide_mask),
        .tick_pos(tick_pos), .beat_pos(beat_pos),
        .ticks_to_next(ticks_to_next),
        .next_key0(next_key0), .next_key1(next_key1),
        .active_count(active_count), .song_end(song_end)
    );

    // ------------------------------------------------------------------
    // DUT 3: bt_cmd_apply 的 S,8 判定
    // ------------------------------------------------------------------
    reg         c2_valid = 1'b0;
    reg  [31:0] c2_code = 32'd0;
    reg  signed [15:0] c2_a0=0, c2_a1=0;
    reg  [2:0]  c2_arg = 3'd0;
    reg         c2_dl_valid = 1'b0;
    wire [3:0]  song_sel;
    wire        run_out, restart_out;
    wire        ap_req;
    wire [3:0]  ap_msg;
    wire [23:0] ap_n0;
    reg         ap_ack = 1'b0;

    bt_cmd_apply u_apply (
        .clk(clk), .rst_n(rst_n),
        .blocked_cmd(1'b0), .song_end(1'b0),
        .cmd_valid(c2_valid), .cmd_code(c2_code),
        .a0(c2_a0), .a1(c2_a1), .ok(1'b1), .arg_cnt(c2_arg),
        .ovf_pulse(1'b0),
        .song_sel(song_sel), .run(run_out), .restart(restart_out),
        .local_song_next(1'b0), .local_play_toggle(1'b0),
        .dl_valid(c2_dl_valid),
        .kt_wr_en(), .kt_idx(), .kt_pitch(), .kt_notes(84'd0),
        .t_set(), .t_val(), .v_set(), .v_val(),
        .o_set(), .o_val(), .f_set(), .f_val(),
        .b_set(), .b_val(), .m_set(), .m_val(),
        .l_set(), .l_val(),
        .reply_req(ap_req), .reply_msg(ap_msg), .reply_n0(ap_n0),
        .reply_ack(ap_ack)
    );

    // ------------------------------------------------------------------
    // 命令发送
    // ------------------------------------------------------------------
    localparam [31:0] C_SB = 32'h53420000, C_E = 32'h45000000, C_SE = 32'h53450000;
    localparam [31:0] C_S  = 32'h53000000;
    localparam [3:0] M_OK=4'd0, M_RDY=4'd2, M_ERR=4'd3, M_DONE=4'd4;

    task send_wr(input [31:0] code, input signed [15:0] v0, v1, v2, v3,
                 input [2:0] cnt);
        begin
            @(negedge clk);
            cmd_code=code; a0=v0; a1=v1; a2=v2; a3=v3; arg_cnt=cnt;
            cmd_valid=1'b1;
            @(negedge clk);
            cmd_valid=1'b0;
            repeat (2) @(negedge clk);
        end
    endtask

    task ack_wr;
        begin
            @(negedge clk); wr_ack=1'b1;
            @(negedge clk); wr_ack=1'b0;
        end
    endtask

    task check(input cond, input [255:0] msg);
        begin
            if (!cond) begin
                $display("** FAIL: %0s", msg);
                errors = errors + 1;
            end
        end
    endtask

    // ------------------------------------------------------------------
    // 起音监视
    // ------------------------------------------------------------------
    integer on_count = 0;
    integer k;
    integer expected_tick [0:7];
    integer expected_slot [0:7];
    integer expected_note [0:7];
    integer exp_n = 0;

    always @(negedge clk) begin
        if (rst_n && (seq_on != 12'd0)) begin
            for (k = 0; k < 12; k = k + 1) begin
                if (seq_on[k]) begin
                    $display("  on  tick=%0d slot=%0d note=%0d vel=%0d gate=%b",
                             tick_pos, k, seq_notes[k*7 +: 7], seq_vels[k*7 +: 7], seq_gate);
                    if (on_count < exp_n) begin
                        if ((tick_pos !== expected_tick[on_count]) ||
                            (k !== expected_slot[on_count]) ||
                            (seq_notes[k*7 +: 7] !== expected_note[on_count][6:0])) begin
                            $display("  ** 第 %0d 个起音不符：期望 tick=%0d slot=%0d note=%0d",
                                     on_count, expected_tick[on_count],
                                     expected_slot[on_count], expected_note[on_count]);
                            errors = errors + 1;
                        end
                    end
                    on_count = on_count + 1;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // 主流程
    // ------------------------------------------------------------------
    initial begin
        repeat (5) @(posedge clk);
        rst_n <= 1'b1;
        repeat (5) @(posedge clk);

        // ===== 第一首：四个单音 =====
        $display("== 下载四个单音 ==");
        send_wr(C_SB, 4, 500, 0, 0, 3'd2);
        check(wr_msg === M_RDY, "SB 应回 RDY");
        check(dl_valid === 1'b0, "SB 后旧下载应立刻失效");
        ack_wr;

        send_wr(C_E, 48, 24, 60, 20, 3'd4);
        send_wr(C_E, 96, 24, 62, 20, 3'd4);
        send_wr(C_E, 144, 24, 64, 20, 3'd4);
        send_wr(C_E, 192, 24, 65, 20, 3'd4);
        send_wr(C_SE, 0, 0, 0, 0, 3'd0);
        check(wr_msg === M_DONE, "SE 应回 DONE");
        check(wr_n0 === 24'd4, "DONE 数量应为 4");
        check(dl_valid === 1'b1, "SE 后 dl_valid 应置位");
        check(dl_events === 8'd4, "dl_events 应为 4");
        check(dl_fpt === 16'd500, "dl_fpt 应为 500");
        ack_wr;

        // S,8 应被接受
        @(negedge clk);
        c2_code=C_S; c2_a0=8; c2_arg=3'd1; c2_dl_valid=1'b1; c2_valid=1'b1;
        @(negedge clk); c2_valid=1'b0; repeat (2) @(negedge clk);
        check(ap_msg === M_OK, "dl_valid=1 时 S,8 应回 OK");
        check(song_sel === 4'd8, "S,8 后 song_sel 应为 8");
        check(run_out === 1'b1, "S,8 后 run 应为 1");
        @(negedge clk); ap_ack=1'b1; @(negedge clk); ap_ack=1'b0;

        expected_tick[0]=48;  expected_slot[0]=0; expected_note[0]=60;
        expected_tick[1]=96;  expected_slot[1]=2; expected_note[1]=62;
        expected_tick[2]=144; expected_slot[2]=4; expected_note[2]=64;
        expected_tick[3]=192; expected_slot[3]=5; expected_note[3]=65;
        exp_n = 4;

        // 播放
        @(negedge clk); restart=1'b1; run=1'b1;
        @(negedge clk); restart=1'b0;
        wait (song_end === 1'b1);
        repeat (5) @(negedge clk);
        check(on_count === 4, "应只有 4 个起音");
        check(seq_gate === 12'd0, "曲终后不应还有按住的槽");
        check(tick_pos >= 16'd216, "曲终 tick 应 >= 216");
        $display("  曲终 tick=%0d，起音数=%0d", tick_pos, on_count);

        // ===== 第二首：同一拍和弦 + 替换旧曲 =====
        $display("== 下载和弦并替换旧曲 ==");
        send_wr(C_SB, 2, 500, 0, 0, 3'd2);
        check(wr_msg === M_RDY, "第二次 SB 应回 RDY");
        check(dl_valid === 1'b0, "第二次 SB 应作废旧曲");
        ack_wr;
        send_wr(C_E, 48, 48, 60, 20, 3'd4);
        send_wr(C_E, 48, 48, 64, 20, 3'd4);
        send_wr(C_SE, 0, 0, 0, 0, 3'd0);
        $display("  第二次 SE: msg=%0d n0=%0d valid=%0d events=%0d",
                 wr_msg, wr_n0, dl_valid, dl_events);
        check(wr_msg === M_DONE, "第二次 SE 应回 DONE");
        check(dl_events === 8'd2, "替换后事件数应为 2");
        ack_wr;

        on_count = 0;
        expected_tick[0]=48; expected_slot[0]=0; expected_note[0]=60;
        expected_tick[1]=48; expected_slot[1]=4; expected_note[1]=64;
        exp_n = 2;

        $display("  RAM: mem0=%h mem1=%h events=%0d valid=%0d ev_ptr=%0d",
                 u_player.mem[0], u_player.mem[1], u_player.events,
                 u_player.dl_valid, u_player.ev_ptr);

        @(negedge clk); restart=1'b1; run=1'b1;
        @(negedge clk); restart=1'b0;
        repeat (3) @(negedge clk);
        $display("  after restart: tick=%0d ev_ptr=%0d song_end=%0d",
                 tick_pos, u_player.ev_ptr, song_end);
        wait (song_end === 1'b1);
        repeat (5) @(negedge clk);
        $display("  chord end: tick=%0d on_count=%0d gate=%b",
                 tick_pos, on_count, seq_gate);
        check(on_count === 2, "和弦应只有 2 个起音");
        check(seq_gate === 12'd0, "和弦曲终后 gate 应清零");

        // ===== 第三首：只发 SB 不发 SE =====
        $display("== 中断下载：S,8 应被拒绝 ==");
        send_wr(C_SB, 3, 500, 0, 0, 3'd2);
        check(wr_msg === M_RDY, "中断 SB 应回 RDY");
        check(dl_valid === 1'b0, "未完成下载时 dl_valid 应为 0");
        ack_wr;

        @(negedge clk);
        c2_code=C_S; c2_a0=8; c2_arg=3'd1; c2_dl_valid=1'b0; c2_valid=1'b1;
        @(negedge clk); c2_valid=1'b0; repeat (2) @(negedge clk);
        check(ap_msg === M_ERR, "dl_valid=0 时 S,8 应回 ERR");
        check(ap_n0 === 24'd3, "S,8 拒绝应回错误码 3");
        @(negedge clk); ap_ack=1'b1; @(negedge clk); ap_ack=1'b0;

        // ===== 总结 =====
        repeat (10) @(negedge clk);
        if (errors == 0) $display("ALL DOWNLOAD-CHAIN TESTS PASSED");
        else             $display("DOWNLOAD-CHAIN TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #20_000_000;
        $display("** 仿真超时");
        $finish;
    end
endmodule
