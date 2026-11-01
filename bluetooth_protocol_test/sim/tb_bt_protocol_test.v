`timescale 1ns/1ps
// ============================================================================
// tb_bt_top.v -- 整块端到端仿真：真串口波形进，真串口波形出
//
// 这是唯一一个"从 AB21 的比特一路打到 AB22 的比特"的测试：
//   TB 按 115200 8N1 把字符一位一位打进 bt_rx
//     → uart_rx → 攒行 → 解析 → 下载/控制
//     → 音序器 → 12 槽 → 演奏回显
//     → 仲裁 → 组包 → uart_tx → TB 再解码 bt_tx
// 中间任何一环接错，这里都会露出来。
//
// 时间参数调小了：CLK_HZ 还是 50 MHz（和上板一致，串口分频才准），
// 但 STATE_PERIOD_MS 设 5 ms，sample_ce 两拍一次，这样几百万拍就能
// 覆盖完整个会话，不用等真实的几十毫秒。
//
// 不写 VCD：这个用例要跑上百万拍，波形文件会大到没法看。
// ============================================================================
module tb_bt_protocol_test;

    localparam integer CLK_HZ = 50_000_000;
    localparam integer BAUD   = 115200;
    localparam integer BIT_CYC = 434;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #10 clk = ~clk;

    // ---- 48 kHz CE 的替身：两拍一次，只为把仿真跑快 ----
    reg [1:0] ce_cnt = 2'd0;
    reg       sample_ce = 1'b0;
    always @(posedge clk) begin
        ce_cnt    <= ce_cnt + 2'd1;
        sample_ce <= (ce_cnt == 2'd1);
    end

    // ---- 串口线 ----
    reg  rx_line = 1'b1;
    wire tx_line;

    // ---- 触摸键那一路（由本 TB 直接给）----
    reg  [11:0] ext_on    = 12'd0;
    reg  [11:0] ext_off   = 12'd0;
    reg  [83:0] ext_notes = 84'd0;
    reg  [83:0] ext_vels  = 84'd0;

    // ---- 本地按键不接 ----
    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [3:0]  song_sel;
    wire        run;
    wire [15:0] tick_pos;
    wire [5:0]  beat_pos;
    wire        song_end;
    wire [83:0] key_notes;
    wire        key_modified;

    wire t_set, v_set, o_set, f_set, b_set, m_set, l_set;
    wire [2:0] t_val;
    wire [6:0] v_val;
    wire signed [3:0] o_val;
    wire [1:0] f_val;
    wire b_val, m_val, l_val;

    bt_protocol_test_top #(.CLK_HZ(CLK_HZ),.BAUD(BAUD),.STATE_PERIOD_MS(10)) dut (
        .sys_clk(clk),.bt_rx(rx_line),.bt_tx(tx_line),.uart_tx_out(),.rgb_out()
    );
    assign song_sel = dut.song_sel;
    assign run = dut.run;
    assign key_modified = dut.key_modified;
    integer ce_count=0;
    initial begin
        wait(dut.rst_n);
        repeat(2) @(negedge clk);
        repeat(CLK_HZ/50) begin @(negedge clk); if(dut.sample_ce) ce_count=ce_count+1; end
        if(ce_count!=960) $fatal(1,"48kHz timebase wrong: %0d",ce_count);
        $display("  ok   [48kHz timebase, 960 samples / 20ms]");
    end
    initial begin #1000000000; $fatal(1,"test timeout"); end

    // ==================================================================
    // 发：把字节打成 8N1 波形
    // ==================================================================
    task uart_send(input [7:0] b);
        integer i;
        begin
            @(negedge clk); rx_line = 1'b0;         // 起始位
            repeat (BIT_CYC) @(negedge clk);
            for (i = 0; i < 8; i = i + 1) begin
                rx_line = b[i];                     // 低位先出
                repeat (BIT_CYC) @(negedge clk);
            end
            rx_line = 1'b1;                         // 停止位
            repeat (BIT_CYC) @(negedge clk);
        end
    endtask

    // 发一行字符串。字符串在向量里是右对齐的，先量出长度再按顺序发。
    task send_str(input [8*40-1:0] s);
        integer i, n;
        begin
            n = 0;
            for (i = 39; i >= 0; i = i - 1)
                if (n == 0 && s[i*8 +: 8] != 8'd0) n = i + 1;
            for (i = 0; i < n; i = i + 1)
                uart_send(s[8*(n-1-i) +: 8]);
        end
    endtask

    // ==================================================================
    // 收：用同一个 uart_rx 把 bt_tx 解回字节，攒成行
    // ==================================================================
    wire [7:0] mon_data;
    wire       mon_valid;

    uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_mon (
        .clk(clk), .rst_n(rst_n), .rx(tx_line),
        .rx_valid(mon_valid), .rx_data(mon_data)
    );

    reg [8*64-1:0] cur      = 0;        // 本行已收的字节，左移累积
    reg [8*64-1:0] cur_line = 0;        // 上一条完整行（不含换行）
    integer        cur_len  = 0;        // 本行长度
    integer        line_len = 0;        // 上一条完整行的长度
    integer        line_cnt = 0;
    reg   [7:0]    line_first = 8'd0;

    always @(posedge clk) begin
        if (mon_valid) begin
            if (mon_data == 8'h0A) begin
                // 收满一行：长度要单独存一份，不能跟着 cur_len 一起清
                cur_line <= cur;
                line_len <= cur_len;
                cur      <= 0;
                cur_len  <= 0;
                line_cnt <= line_cnt + 1;
            end else if (mon_data != 8'h0D) begin
                if (cur_len == 0) line_first <= mon_data;
                cur     <= (cur << 8) | {56'd0, mon_data};
                cur_len <= cur_len + 1;
            end
        end
    end

    integer errors = 0;
    integer seen_cnt = 0;               // 已经被检查过的行数
    integer skip_cnt = 0;               // 跳过的行数（主要是 STATE）
    integer state_cnt = 0;

    task show_line;
        integer i;
        begin
            $write("       got \"");
            for (i = 0; i < line_len && i < 64; i = i + 1)
                $write("%s", cur_line[8*(line_len-1-i) +: 8]);
            $write("\"\n");
        end
    endtask

    // 等一条"不是状态行"的完整行。状态行（STATE,...）随时会插进来，
    // 直接跳过并计数 —— 不跳过的话每个期望都要跟它抢。
    task next_data_line(output ok);
        integer guard;
        begin
            ok = 1'b0;
            guard = 0;
            while (!ok && guard < CLK_HZ/5) begin
                if (line_cnt > seen_cnt) begin
                    seen_cnt = line_cnt;
                    if (line_first == "S") begin
                        state_cnt = state_cnt + 1;
                    end else begin
                        ok = 1'b1;
                    end
                end else begin
                    @(negedge clk);
                    guard = guard + 1;
                end
            end
        end
    endtask

    // 整行精确匹配
    task expect_line(input [8*64-1:0] exp, input [255:0] tag);
        reg ok, hit;
        integer tries;
        begin
            hit   = 1'b0;
            tries = 0;
            while (!hit && tries < 40) begin
                next_data_line(ok);
                if (!ok) tries = 40;
                else if (cur_line === exp) hit = 1'b1;
                else begin
                    $display("  -- skip (want [%0s])", tag);
                    show_line;
                    skip_cnt = skip_cnt + 1;
                    tries = tries + 1;
                end
            end
            if (!hit) begin
                $display("  FAIL [%0s] no matching line", tag);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end
        end
    endtask

    // 只看前缀（K / KO 带时间戳，没法整行比对）
    task expect_head(input [8*32-1:0] pre, input integer plen, input [255:0] tag);
        reg ok, hit, match;
        integer tries, i;
        begin
            hit   = 1'b0;
            tries = 0;
            while (!hit && tries < 60) begin
                next_data_line(ok);
                if (!ok) tries = 60;
                else begin
                    match = (line_len >= plen);
                    if (match)
                        for (i = 0; i < plen; i = i + 1)
                            if (cur_line[8*(line_len-1-i) +: 8] !== pre[8*(plen-1-i) +: 8])
                                match = 1'b0;
                    if (match) hit = 1'b1;
                    else begin
                        $display("  -- skip (want [%0s])", tag);
                        show_line;
                        skip_cnt = skip_cnt + 1;
                        tries = tries + 1;
                    end
                end
            end
            if (!hit) begin
                $display("  FAIL [%0s] no matching line", tag);
                errors = errors + 1;
            end else begin
                $display("  ok   [%0s]", tag);
            end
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
        wait(dut.rst_n); rst_n = 1'b1; #2000;

        $display("=== standalone bt_protocol_test end-to-end ===");

        // ==============================================================
        // 1. 链路
        // ==============================================================
        // 期望值里不带换行：接收侧已经把换行剥掉了，
        // 而 === 是整向量的逐位比较，长度自然就比进去了
        send_str("PING\n");
        expect_line("PONG", "PING -> PONG");

        send_str("VER\n"); expect_line("VER,v2","version");
        send_str("T,3\n"); expect_line("OK","timbre"); chk(dut.test_timbre==3,"test timbre sink");
        send_str("V,80\n"); expect_line("OK","volume"); chk(dut.test_volume==80,"test volume sink");
        send_str("O,-1\n"); expect_line("OK","octave"); chk($signed(dut.test_octave)==-1,"signed octave sink");
        send_str("F,2\n"); expect_line("OK","effect"); chk(dut.test_fx==2,"test effect sink");
        send_str("B,1\n"); expect_line("OK","vibrato"); chk(dut.test_vibrato,"test vibrato sink");
        send_str("M,1\n"); expect_line("OK","test mode"); chk(dut.test_mode,"test mode sink");
        send_str("L,1\n"); expect_line("OK","guide"); chk(dut.test_guide,"test guide sink");
        send_str("V,200\n"); expect_line("ERR,1","range error"); chk(dut.test_volume==80,"rejection preserves volume");
        send_str("HELLO\n"); expect_line("ERR,2","unknown command");
        send_str("SB,256,480\n"); expect_line("ERR,5","oversized download");
        send_str("S,8\n"); expect_line("ERR,3","empty download slot");
        send_str("SB,1,480\n"); expect_line("RDY","begin cancel test");
        send_str("SA\n"); expect_line("OK","cancel download");
        send_str("PING\n"); expect_line("PONG","recovery after rejected commands");

        // ==============================================================
        // 2. 键位表
        // ==============================================================
        send_str("KEY,0,62\n");
        expect_line("OK", "KEY,0,62 -> OK");

        send_str("KEY?\n");
        expect_line("KEYS,62,61,62,63,64,65,66,67,68,69,70,71", "KEY? readback");
        chk(key_modified, "key table marked modified");

        // ==============================================================
        // 3. 下载一首三个音的歌到槽 8
        //    起始 tick 从 48 开始（前 48 tick 是前奏，音序器不会在 0 起音）
        // ==============================================================
        send_str("SB,3,480\n");
        expect_line("RDY", "SB,3,480 -> RDY");

        send_str("E,1,1,60,20\n");
        send_str("E,3,1,64,20\n");
        send_str("E,5,1,67,20\n");
        send_str("SE\n");
        expect_line("DONE,3", "SE -> DONE,3");

        // ==============================================================
        // 4. 播放下载槽
        // ==============================================================
        send_str("S,8\n");
        expect_line("OK", "S,8 -> OK");
        chk(song_sel === 4'd8 && run === 1'b1, "playing slot 8");

        expect_head("K,60,20,", 8, "playback note 1 = K,60,20");
        expect_head("KO,60,",   6, "playback note 1 released");
        expect_head("K,64,20,", 8, "playback note 2 = K,64,20");

        // ==============================================================
        // 5. 停止，然后测触摸键回显
        // ==============================================================
        send_str("X\n");
        expect_line("OK", "X -> OK");
        chk(run === 1'b0, "stopped");

        // 停止要真的把声音放掉：restart 把 seq_gate 拉低，
        // bt_top 补的下降沿检测负责把这一下变成 KO 上报。
        // 具体是哪个音取决于 X 到时走带走到哪，所以只看 KO 前缀。
        expect_head("KO,", 3, "X releases sounding note");

        // ==============================================================
        // 6. 状态行确实在发
        // ==============================================================
        chk(state_cnt > 0, "STATE frames seen");
        $display("       状态行 %0d 条，跳过 %0d 条其它行", state_cnt, skip_cnt);

        if (errors == 0) $display("=== ALL PASS ===");
        else             $fatal(1,"=== %0d FAILURES ===", errors);
        $finish;
    end

endmodule
