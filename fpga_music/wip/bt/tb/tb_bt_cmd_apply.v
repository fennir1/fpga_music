`timescale 1ns/1ps
// ============================================================================
// tb_bt_cmd_apply.v -- 控制命令分发仿真
//
// 不走串口，直接驱动 bt_cmd_parse 的输出信号。
//
// 覆盖：
//   - PING / VER / KEY? 三种"只回包不改状态"的命令
//   - T/V/O/F/B/M/L 每条：合法值要打脉冲并给出正确数值，
//     越界值回 ERR,1 且**不许打脉冲**
//   - S,n：内置曲目、下载槽（有/无）、越界
//   - X：停播但不清曲目位置
//   - KEY,idx,pitch 越界、KEY? 回读
//   - 未知命令、语法错、整行超长
//   - SB/E/SE/SA 必须一声不吭（归 bt_song_writer 管）
//   - 本地按键 ext_*：最后动的赢
// ============================================================================
module tb_bt_cmd_apply;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;

    // ---- 模拟 bt_cmd_parse 的输出 ----
    reg        cmd_valid = 1'b0;
    reg [31:0] cmd_code  = 32'd0;
    reg signed [15:0] a0 = 16'sd0, a1 = 16'sd0;
    reg [2:0]  arg_cnt   = 3'd0;
    reg        ok        = 1'b1;
    reg        ovf       = 1'b0;

    // ---- 本地按键 ----
    reg [3:0]  ext_song_sel = 4'd0;
    reg        ext_auto_play = 1'b0;
    reg        ext_restart   = 1'b0;

    reg        dl_valid = 1'b0;
    reg [83:0] kt_notes = 84'd0;

    // ---- 输出 ----
    wire [3:0]  song_sel;
    wire        run;
    wire        restart;
    wire        kt_wr_en;
    wire [3:0]  kt_idx;
    wire [6:0]  kt_pitch;
    wire        t_set, v_set, o_set, f_set, b_set, m_set, l_set;
    wire [2:0]  t_val;
    wire [6:0]  v_val;
    wire signed [3:0] o_val;
    wire [1:0]  f_val;
    wire        b_val, m_val, l_val;

    wire        reply_req;
    wire [3:0]  reply_msg;
    wire [23:0] reply_n0;
    reg         reply_ack = 1'b0;

    // 下载会话忙（由 bt_song_writer 报），拉高期间所有控制命令回 ERR,3
    reg         blocked_cmd = 1'b0;
    // 音序器曲终标志：本模块只在它上升沿停一次表
    reg         song_end = 1'b0;

    bt_cmd_apply dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .blocked_cmd(blocked_cmd),
        .song_end   (song_end),
        .cmd_valid  (cmd_valid),
        .cmd_code   (cmd_code),
        .a0         (a0),
        .a1         (a1),
        .ok         (ok),
        .arg_cnt    (arg_cnt),
        .ovf_pulse  (ovf),
        .song_sel   (song_sel),
        .run        (run),
        .restart    (restart),
        .ext_song_sel (ext_song_sel),
        .ext_auto_play(ext_auto_play),
        .ext_restart  (ext_restart),
        .dl_valid   (dl_valid),
        .kt_wr_en   (kt_wr_en),
        .kt_idx     (kt_idx),
        .kt_pitch   (kt_pitch),
        .kt_notes   (kt_notes),
        .t_set (t_set), .t_val (t_val),
        .v_set (v_set), .v_val (v_val),
        .o_set (o_set), .o_val (o_val),
        .f_set (f_set), .f_val (f_val),
        .b_set (b_set), .b_val (b_val),
        .m_set (m_set), .m_val (m_val),
        .l_set (l_set), .l_val (l_val),
        .reply_req (reply_req),
        .reply_msg (reply_msg),
        .reply_n0  (reply_n0),
        .reply_ack (reply_ack)
    );

    // ---- 命令字 ----
    localparam [31:0] C_PING = 32'h50494E47, C_T = 32'h54000000,
                      C_V = 32'h56000000, C_O = 32'h4F000000,
                      C_F = 32'h46000000, C_B = 32'h42000000,
                      C_M = 32'h4D000000, C_L = 32'h4C000000,
                      C_S = 32'h53000000, C_X = 32'h58000000,
                      C_KEY = 32'h4B455900, C_KEYQ = 32'h4B45593F,
                      C_VER = 32'h56455200, C_Q = 32'h51000000,
                      C_E = 32'h45000000, C_SB = 32'h53420000,
                      C_SE = 32'h53450000, C_SA = 32'h53410000;

    localparam [3:0] M_OK = 4'd0, M_PONG = 4'd1, M_ERR = 4'd3,
                     M_KEYS = 4'd5, M_VER = 4'd8;

    localparam [23:0] E_RANGE = 24'd1, E_ARGS = 24'd2,
                      E_STATE = 24'd3, E_OVF = 24'd4;

    integer errors = 0;

    // ---- 抓回包 ----
    reg        r_flag = 1'b0;
    reg [3:0]  r_msg  = 4'd0;
    reg [23:0] r_n0   = 24'd0;

    always @(posedge clk) begin
        if (reply_req && !r_flag) begin
            r_flag <= 1'b1;
            r_msg  <= reply_msg;
            r_n0   <= reply_n0;
        end
    end

    // ---- 抓脉冲：脉冲只维持一拍，用粘滞位记下来 ----
    reg [7:0] seen;
    reg       seen_restart, seen_kt;
    always @(posedge clk) begin
        if (t_set) seen[0] <= 1'b1;
        if (v_set) seen[1] <= 1'b1;
        if (o_set) seen[2] <= 1'b1;
        if (f_set) seen[3] <= 1'b1;
        if (b_set) seen[4] <= 1'b1;
        if (m_set) seen[5] <= 1'b1;
        if (l_set) seen[6] <= 1'b1;
        if (restart)  seen_restart <= 1'b1;
        if (kt_wr_en) seen_kt      <= 1'b1;
    end

    task clear_seen;
        begin
            seen = 8'd0;
            seen_restart = 1'b0;
            seen_kt      = 1'b0;
        end
    endtask

    task send(input [31:0] code, input [2:0] n,
              input integer v0, input integer v1, input okv);
        begin
            r_flag = 1'b0;
            @(negedge clk);
            cmd_code  = code;
            arg_cnt   = n;
            a0 = v0; a1 = v1;
            ok        = okv;
            cmd_valid = 1'b1;
            @(negedge clk);
            cmd_valid = 1'b0;
        end
    endtask

    task expect_reply(input [3:0] m, input [23:0] n, input [255:0] tag);
        integer guard;
        begin
            guard = 0;
            while (!reply_req && guard < 20) begin
                @(negedge clk);
                guard = guard + 1;
            end
            if (!reply_req) begin
                $display("  FAIL [%0s] no reply", tag);
                errors = errors + 1;
            end else if (reply_msg !== m || reply_n0 !== n) begin
                $display("  FAIL [%0s] want msg=%0d n=%0d, got msg=%0d n=%0d",
                         tag, m, n, reply_msg, reply_n0);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end
            @(negedge clk); reply_ack = 1'b1;
            @(negedge clk); reply_ack = 1'b0;
            @(negedge clk);
            if (reply_req !== 1'b0) begin
                $display("  FAIL [%0s] reply_req did not clear after ack", tag);
                errors = errors + 1;
            end
            r_flag = 1'b0;
        end
    endtask

    task no_reply(input [255:0] tag);
        integer i;
        begin
            for (i = 0; i < 6; i = i + 1) @(negedge clk);
            if (reply_req || r_flag) begin
                $display("  FAIL [%0s] unexpected reply msg=%0d n=%0d",
                         tag, reply_msg, reply_n0);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end
            r_flag = 1'b0;
        end
    endtask

    task chk(input cond, input [255:0] tag);
        begin
            if (!cond) begin
                $display("  FAIL [%0s]", tag);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end
        end
    endtask

    initial begin
        $dumpfile("tb_bt_cmd_apply.vcd");
        $dumpvars(0, tb_bt_cmd_apply);

        #200; rst_n = 1'b1; #200;

        $display("=== bt_cmd_apply test ===");

        // ==============================================================
        // 1. 只回包、不改状态
        // ==============================================================
        send(C_PING, 3'd0, 0, 0, 1'b1);
        expect_reply(M_PONG, 24'd0, "PING -> PONG");

        send(C_VER, 3'd0, 0, 0, 1'b1);
        expect_reply(M_VER, 24'd0, "VER -> VER,v2");

        kt_notes = {7'd71, 7'd70, 7'd69, 7'd68, 7'd67, 7'd66,
                    7'd65, 7'd64, 7'd63, 7'd62, 7'd61, 7'd60};
        send(C_KEYQ, 3'd0, 0, 0, 1'b1);
        expect_reply(M_KEYS, 24'd0, "KEY? -> KEYS");

        // ==============================================================
        // 2. 音色
        // ==============================================================
        clear_seen();
        send(C_T, 3'd1, 3, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "T,3 -> OK");
        chk(seen[0] && t_val === 3'd3, "T,3 pulse + value");

        clear_seen();
        send(C_T, 3'd1, 7, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "T,7 (guitar) -> OK");
        chk(seen[0] && t_val === 3'd7, "T,7 value");

        clear_seen();
        send(C_T, 3'd1, 6, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "T,6 -> ERR,1");
        chk(!seen[0] && t_val === 3'd7, "T,6 must not change value");

        send(C_T, 3'd1, 8, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "T,8 -> ERR,1");

        send(C_T, 3'd0, 0, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "T without arg -> ERR,1");

        // ==============================================================
        // 3. 音量 / 八度 / 效果 / 颤音 / 测试 / LED
        // ==============================================================
        clear_seen();
        send(C_V, 3'd1, 100, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "V,100 -> OK");
        chk(seen[1] && v_val === 7'd100, "V,100 pulse + value");

        send(C_V, 3'd1, 128, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "V,128 -> ERR,1");

        clear_seen();
        send(C_O, 3'd1, -2, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "O,-2 -> OK");
        chk(seen[2] && o_val === -4'sd2, "O,-2 pulse + value");

        send(C_O, 3'd1, 3, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "O,3 -> ERR,1");

        clear_seen();
        send(C_F, 3'd1, 3, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "F,3 -> OK");
        chk(seen[3] && f_val === 2'd3, "F,3 pulse + value");

        send(C_F, 3'd1, 4, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "F,4 -> ERR,1");

        clear_seen();
        send(C_B, 3'd1, 1, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "B,1 -> OK");
        chk(seen[4] && b_val === 1'b1, "B,1 pulse + value");

        clear_seen();
        send(C_M, 3'd1, 1, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "M,1 -> OK");
        chk(seen[5] && m_val === 1'b1, "M,1 pulse + value");

        clear_seen();
        send(C_L, 3'd1, 0, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "L,0 -> OK");
        chk(seen[6] && l_val === 1'b0, "L,0 pulse + value");

        send(C_L, 3'd1, 2, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "L,2 -> ERR,1");

        // ==============================================================
        // 4. 播放 / 停止
        // ==============================================================
        clear_seen();
        send(C_S, 3'd1, 2, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "S,2 -> OK");
        chk(seen_restart && song_sel === 4'd2 && run === 1'b1,
            "S,2 sets song/run and restarts");

        // 下载槽还没下完
        dl_valid = 1'b0;
        clear_seen();
        send(C_S, 3'd1, 8, 0, 1'b1);
        expect_reply(M_ERR, E_STATE, "S,8 without download -> ERR,3");
        chk(!seen_restart && song_sel === 4'd2, "S,8 rejected leaves song alone");

        // 下载完了就能放
        dl_valid = 1'b1;
        clear_seen();
        send(C_S, 3'd1, 8, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "S,8 after download -> OK");
        chk(seen_restart && song_sel === 4'd8 && run === 1'b1, "S,8 selects slot 8");

        // 4、5 是复杂曲（多声部播放器），和 0-3 一样属于内置曲目
        clear_seen();
        send(C_S, 3'd1, 4, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "S,4 -> OK");
        chk(seen_restart && song_sel === 4'd4 && run === 1'b1,
            "S,4 selects complex song 4");

        clear_seen();
        send(C_S, 3'd1, 5, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "S,5 -> OK");
        chk(seen_restart && song_sel === 4'd5 && run === 1'b1,
            "S,5 selects complex song 5");

        // 6、7 既不是内置曲也不是下载槽，必须仍然报越界
        clear_seen();
        send(C_S, 3'd1, 6, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "S,6 -> ERR,1");
        chk(!seen_restart && song_sel === 4'd5, "S,6 rejected leaves song alone");

        send(C_S, 3'd1, 7, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "S,7 -> ERR,1");

        // X 停表 + 打一拍 restart：不 restart 的话
        // 音序器正在响的音 seq_gate 会一直挂着，声音停不下来
        clear_seen();
        send(C_X, 3'd0, 0, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "X -> OK");
        chk(seen_restart && run === 1'b0 && song_sel === 4'd5,
            "X stops and releases sounding notes");

        // ==============================================================
        // 4b. 曲终自动停 / 下载忙拒绝
        // ==============================================================
        clear_seen();
        send(C_S, 3'd1, 0, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "S,0 -> OK");
        chk(run === 1'b1, "S,0 starts playback");

        // 曲终上升沿停一次表
        song_end = 1'b1;
        repeat (4) @(posedge clk);
        chk(run === 1'b0, "song_end rise stops playback");

        // 曲终之后 song_end 会一直挂着高，直到下一次 restart 才清。
        // 这期间选下一首必须照常起播：按电平判的话，新播放器刚提交完
        // tick 0 那一批就被重新按停，曲子停在第一拍不动。
        clear_seen();
        send(C_S, 3'd1, 4, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "S,4 while song_end high -> OK");
        repeat (8) @(posedge clk);
        chk(run === 1'b1, "song_end held high must not re-stop the next song");
        song_end = 1'b0;
        repeat (2) @(posedge clk);

        // 下载会话忙：控制命令一律 ERR,3，且不许改播放状态
        blocked_cmd = 1'b1;
        clear_seen();
        send(C_S, 3'd1, 1, 0, 1'b1);
        expect_reply(M_ERR, E_STATE, "S,1 while blocked -> ERR,3");
        chk(!seen_restart && song_sel === 4'd4, "blocked command leaves song alone");
        blocked_cmd = 1'b0;

        // ==============================================================
        // 5. 键位表
        // ==============================================================
        clear_seen();
        send(C_KEY, 3'd2, 0, 62, 1'b1);
        expect_reply(M_OK, 24'd0, "KEY,0,62 -> OK");
        chk(seen_kt && kt_idx === 4'd0 && kt_pitch === 7'd62,
            "KEY write pulse + value");

        clear_seen();
        send(C_KEY, 3'd2, 12, 60, 1'b1);
        expect_reply(M_ERR, E_RANGE, "KEY,12,60 -> ERR,1");
        chk(!seen_kt, "KEY idx 12 must not write");

        send(C_KEY, 3'd2, 0, 128, 1'b1);
        expect_reply(M_ERR, E_RANGE, "KEY,0,128 -> ERR,1");

        send(C_KEY, 3'd1, 0, 0, 1'b1);
        expect_reply(M_ERR, E_RANGE, "KEY one arg -> ERR,1");

        // ==============================================================
        // 6. 错误路径
        // ==============================================================
        send(C_Q, 3'd0, 0, 0, 1'b1);
        expect_reply(M_ERR, E_ARGS, "unknown Q -> ERR,2");

        send(C_V, 3'd1, 50, 0, 1'b0);       // 解析器报语法错
        expect_reply(M_ERR, E_ARGS, "syntax error -> ERR,2");

        clear_seen();
        @(negedge clk); ovf = 1'b1;
        @(negedge clk); ovf = 1'b0;
        expect_reply(M_ERR, E_OVF, "line too long -> ERR,4");
        chk(!seen[1], "overrun must not execute the command");

        // ==============================================================
        // 7. 下载四条必须不吭声（归 bt_song_writer）
        // ==============================================================
        send(C_SB, 3'd2, 3, 500, 1'b1);
        no_reply("SB ignored");
        send(C_E, 3'd4, 0, 48, 1'b1);
        no_reply("E ignored");
        send(C_SE, 3'd0, 0, 0, 1'b1);
        no_reply("SE ignored");
        send(C_SA, 3'd0, 0, 0, 1'b1);
        no_reply("SA ignored");

        // ==============================================================
        // 8. 本地按键：最后动的赢
        // ==============================================================
        // 蓝牙选 S,1 之后，本地按键再换到 3
        send(C_S, 3'd1, 1, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "S,1 before local button");
        chk(song_sel === 4'd1, "S,1 selects song 1");

        clear_seen();
        @(negedge clk); ext_song_sel = 4'd3;
        repeat (3) @(negedge clk);
        chk(seen_restart && song_sel === 4'd3 && run === 1'b1,
            "local button overrides to song 3");

        // 本地按键是靠"值变了"触发的，所以要先让它变成 1 再变回 0，
        // 否则 0→0 不算一次操作
        @(negedge clk); ext_auto_play = 1'b1;
        repeat (3) @(negedge clk);
        chk(run === 1'b1, "local play");

        @(negedge clk); ext_auto_play = 1'b0;
        repeat (3) @(negedge clk);
        chk(run === 1'b0, "local pause");

        // 之后蓝牙再选曲，蓝牙赢
        send(C_S, 3'd1, 0, 0, 1'b1);
        expect_reply(M_OK, 24'd0, "S,0 after local button");
        chk(song_sel === 4'd0, "bluetooth wins again");

        if (errors == 0) $display("=== ALL PASS ===");
        else             $display("=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
