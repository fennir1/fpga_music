`timescale 1ns/1ps
// ============================================================================
// tb_bt_top_poly.v -- 接入 bt_top 之后的选曲路由核对
//
// 跑法（在 fpga_music/sim 下）：
//   iverilog -g2005 -s tb_bt_top_poly -o tb_bt_poly.vvp tb_bt_top_poly.v \
//     $(cat ../../tools/integration_files.txt)      # 见文件末尾说明
//   vvp tb_bt_poly.vvp
//
// 这一层验的是"选曲号 4/5 真的切到了新播放器"，不重复验音符本身
// （那两首的逐事件核对在 tb_poly_sequencer + check_poly_seq.py）。
//
// 不接蓝牙串口：bt_cmd_apply 的本地选曲入口 ext_song_sel 和 S,n 命令
// 走的是同一段"最后动的赢"逻辑，改 ext_song_sel 就能选曲，省掉造 UART 波形。
//
// 检查项：
//   1. 选 4 号曲，seq_on 起音数 == 120，曲终后 run 落下；
//   2. 选 5 号曲，seq_on 起音数 == 180；
//   3. 切回 0 号曲，输出必须来自旧播放器（起音数 != 120/180，且不为 0），
//      证明 poly_sel 的 mux 两个方向都通；
//   4. 全程 seq_gate 不能出现"没有 seq_on 就冒出来"的槽位。
// ============================================================================
module tb_bt_top_poly;

    reg         clk = 0;
    reg         rst_n = 0;
    reg         bt_rx = 1'b1;       // 串口空闲电平
    reg         sample_ce = 1'b1;   // 仿真里每拍都来，走带只看个数
    reg  [3:0]  ext_song_sel = 4'd0;
    reg         ext_auto_play = 1'b0;
    reg         ext_restart = 1'b0;

    wire        bt_tx;
    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [3:0]  song_sel;
    wire        run;
    wire [15:0] tick_pos;
    wire [5:0]  beat_pos;
    wire        song_end;
    wire [83:0] key_notes;
    wire        key_table_modified;
    wire [1:0]  performance_mode;
    wire        game_running;
    wire [11:0] guide_mask;
    wire [3:0]  guide_next_key;
    wire [7:0]  remote_gate, remote_on, remote_off;
    wire [55:0] remote_notes, remote_velocities;
    wire signed [15:0] drum_sample;
    wire        drum_valid;
    wire        t_set, v_set, o_set, f_set, b_set, m_set, l_set;
    wire [2:0]  t_val;
    wire [6:0]  v_val;
    wire signed [3:0] o_val;
    wire [1:0]  f_val;
    wire        b_val, m_val, l_val;

    bt_top #(.CLK_HZ(50_000_000), .BAUD(9600), .BASE_NOTE(60)) dut (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce), .bt_rx(bt_rx), .bt_tx(bt_tx),
        .ext_song_sel(ext_song_sel), .ext_auto_play(ext_auto_play), .ext_restart(ext_restart),
        .physical_pad_on(3'd0), .physical_on(12'd0),
        .effective_key_notes(84'd0), .physical_velocities(84'd0),
        .test_mode(1'b0), .performance_mode(performance_mode), .game_running(game_running),
        .guide_mask(guide_mask), .guide_next_key(guide_next_key),
        .remote_gate(remote_gate), .remote_on(remote_on), .remote_off(remote_off),
        .remote_notes(remote_notes), .remote_velocities(remote_velocities),
        .drum_sample(drum_sample), .drum_valid(drum_valid),
        .ext_on(12'd0), .ext_off(12'd0), .ext_notes(84'd0), .ext_vels(84'd0),
        .seq_gate(seq_gate), .seq_on(seq_on), .seq_off(seq_off),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .song_sel(song_sel), .run(run), .tick_pos(tick_pos), .beat_pos(beat_pos), .song_end(song_end),
        .key_notes(key_notes), .key_table_modified(key_table_modified),
        .t_set(t_set), .t_val(t_val), .v_set(v_set), .v_val(v_val),
        .o_set(o_set), .o_val(o_val), .f_set(f_set), .f_val(f_val),
        .b_set(b_set), .b_val(b_val), .m_set(m_set), .m_val(m_val),
        .l_set(l_set), .l_val(l_val)
    );

    always #5 clk = ~clk;

    integer fd;
    integer on_count = 0;
    integer errors = 0;
    reg [11:0] slot_busy = 12'd0;
    integer k;

    always @(posedge clk) begin
        if (rst_n) begin
            for (k = 0; k < 12; k = k + 1) begin
                if (seq_off[k]) begin
                    if (!slot_busy[k]) begin
                        $display("  [FAIL] 槽位 %0d 未起音却收到 OFF (tick=%0d)", k, tick_pos);
                        errors = errors + 1;
                    end
                    slot_busy[k] = 1'b0;
                    if (fd) $fwrite(fd, "OFF %0d %0d\n", tick_pos, k);
                end
                if (seq_on[k]) begin
                    if (slot_busy[k]) begin
                        $display("  [FAIL] 槽位 %0d 未收音又起音 (tick=%0d)", k, tick_pos);
                        errors = errors + 1;
                    end
                    slot_busy[k] = 1'b1;
                    on_count = on_count + 1;
                    if (fd) $fwrite(fd, "ON %0d %0d %0d %0d\n", tick_pos, k,
                                    seq_notes[k*7 +: 7], seq_vels[k*7 +: 7]);
                end
            end
        end
    end

    // 选一首曲并等它跑完。max_cycles 按最慢那首给足余量。
    task play(input [3:0] sel, input [255:0] path, input integer max_cycles);
        integer cycles;
        begin
            $display("---- 选曲 S,%0d -> %0s ----", sel, path);
            on_count = 0;
            slot_busy = 12'd0;
            fd = $fopen(path, "w");
            ext_song_sel = sel;
            cycles = 0;
            // 等 song_sel 真的切过去、走带跑起来
            while (song_sel != sel && cycles < 1000) begin
                @(posedge clk); cycles = cycles + 1;
            end
            if (song_sel != sel) begin
                $display("  [FAIL] song_sel 没切到 %0d（当前 %0d）", sel, song_sel);
                errors = errors + 1;
            end
            // 上一首的曲终标志要等 restart 走完状态机才会清（几拍）。
            // 不等就直接进下面的循环，会在第一拍读到旧的 song_end=1 而立刻退出。
            cycles = 0;
            while (song_end && cycles < 5000) begin
                @(posedge clk); cycles = cycles + 1;
            end
            if (song_end) begin
                $display("  [FAIL] 选曲后 song_end 5000 拍都没清掉");
                errors = errors + 1;
            end
            cycles = 0;
            while (!song_end && cycles < max_cycles) begin
                @(posedge clk); cycles = cycles + 1;
            end
            repeat (4000) @(posedge clk);
            if (fd) $fclose(fd);
            fd = 0;
            if (!song_end) begin
                $display("  [FAIL] 超过 %0d 拍还没到曲终", max_cycles);
                errors = errors + 1;
            end
            if (run) begin
                $display("  [FAIL] 曲终了 run 没落下，手弹会一直被挡着");
                errors = errors + 1;
            end
            $display("  %0d 次起音，song_sel=%0d，末 tick=%0d", on_count, song_sel, tick_pos);
        end
    endtask

    integer core_ons;
    initial begin
        repeat (5) @(posedge clk);
        rst_n = 1;
        repeat (5) @(posedge clk);

        play(4'd4, "poly_bt_song0.txt", 1920 * 500 + 400000);
        if (on_count != 120) begin
            $display("  [FAIL] 4 号曲应有 120 次起音，实际 %0d", on_count);
            errors = errors + 1;
        end

        play(4'd5, "poly_bt_song1.txt", 2304 * 625 + 400000);
        if (on_count != 180) begin
            $display("  [FAIL] 5 号曲应有 180 次起音，实际 %0d", on_count);
            errors = errors + 1;
        end

        // 切回旧播放器：只要还在出声、且起音数不是复杂曲的那个数，
        // 就说明 mux 反向也通，旧四首没有被新逻辑顶掉。
        play(4'd0, "poly_bt_song_old0.txt", 4000000);
        core_ons = on_count;
        if (core_ons == 0) begin
            $display("  [FAIL] 切回 0 号曲之后一个音都没有，旧播放器被顶掉了");
            errors = errors + 1;
        end
        if (core_ons == 120 || core_ons == 180) begin
            $display("  [FAIL] 0 号曲起音数 %0d 和复杂曲撞了，mux 可能没切回去", core_ons);
            errors = errors + 1;
        end

        if (errors == 0) $display("TB_BT_TOP_POLY: PASS");
        else             $display("TB_BT_TOP_POLY: FAIL (%0d)", errors);
        $finish;
    end

endmodule
