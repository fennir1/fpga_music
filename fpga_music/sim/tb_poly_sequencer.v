`timescale 1ns/1ps
// ============================================================================
// tb_poly_sequencer.v -- 多声部音序器逐事件核对
//
// 跑法（在 fpga_music/sim 下）：
//   iverilog -g2005 -s tb_poly_sequencer -o tb_poly.vvp tb_poly_sequencer.v \
//     ../src/sequencer/poly_sequencer.v ../src/sequencer/poly_song_rom.v
//   vvp tb_poly.vvp
//
// 输出 poly_seq_song0.txt / poly_seq_song1.txt，每行一次起音或收音：
//   ON  <tick> <slot> <note> <vel>
//   OFF <tick> <slot>
// 再由 tools/check_poly_seq.py 与 songs/poly/*.json 逐事件比对。
//
// 仿真里 sample_ce 每拍都拉高，所以 1 tick = frames_per_tick 个时钟。
// 这样一首 30 秒的曲子只要 2304*625 ≈ 1.44M 个时钟，比按真实 48 kHz
// 采样率跑快 48000 倍。走带逻辑本身与采样率无关，只看 sample_ce 的个数。
//
// 除逐事件比对外，本 TB 还就地检查几条不变量：
//   - active_count 必须等于 seq_gate 的置位数；
//   - 同一个槽位不能在没有 OFF 的情况下被第二个 ON 占用（重触发除外）；
//   - 曲终时所有槽位必须已经释放。
// ============================================================================
module tb_poly_sequencer;

    reg         clk = 0;
    reg         rst_n = 0;
    reg         sample_ce = 1;
    reg  [1:0]  song_sel = 0;
    reg         run = 0;
    reg         restart = 0;
    reg         loop_en = 0;

    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [11:0] guide_mask;
    wire [15:0] tick_pos;
    wire [5:0]  beat_pos;
    wire [15:0] ticks_to_next;
    wire [3:0]  next_key0, next_key1;
    wire [15:0] active_count;
    wire        song_end;

    poly_sequencer dut (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .song_sel(song_sel), .run(run), .restart(restart), .loop_en(loop_en),
        .seq_gate(seq_gate), .seq_on(seq_on), .seq_off(seq_off),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .guide_mask(guide_mask),
        .tick_pos(tick_pos), .beat_pos(beat_pos),
        .ticks_to_next(ticks_to_next),
        .next_key0(next_key0), .next_key1(next_key1),
        .active_count(active_count), .song_end(song_end)
    );

    always #5 clk = ~clk;   // 100 MHz 仿真时钟，只为跑得快

    // ---- 输出文件 ----
    integer fd;
    integer on_count = 0;
    integer off_count = 0;
    integer errors = 0;
    integer k;
    reg [11:0] slot_busy = 12'd0;   // 每个槽位是否处于"已起音未收音"

    task fail(input [255:0] msg);
        begin
            errors = errors + 1;
            $display("  [FAIL] %0s (tick=%0d)", msg, tick_pos);
        end
    endtask

    // 记录起音/收音，并就地检查不变量
    always @(posedge clk) begin
        if (rst_n) begin
            if (active_count !== (seq_gate[0] + seq_gate[1] + seq_gate[2] + seq_gate[3]
                                + seq_gate[4] + seq_gate[5] + seq_gate[6] + seq_gate[7]
                                + seq_gate[8] + seq_gate[9] + seq_gate[10] + seq_gate[11])) begin
                fail("active_count 与 seq_gate 置位数不符");
            end

            for (k = 0; k < 12; k = k + 1) begin
                if (seq_off[k]) begin
                    if (!slot_busy[k]) fail("槽位未起音却收到 OFF");
                    slot_busy[k] = 1'b0;
                    off_count = off_count + 1;
                    if (fd) $fwrite(fd, "OFF %0d %0d\n", tick_pos, k);
                end
                if (seq_on[k]) begin
                    // 同一拍既有 OFF 又有 ON 是合法的"同槽位紧接重触发"，
                    // 上面先处理 OFF，所以这里 slot_busy 已经是 0。
                    if (slot_busy[k]) fail("槽位还没收音就再次起音");
                    slot_busy[k] = 1'b1;
                    on_count = on_count + 1;
                    if (fd) $fwrite(fd, "ON %0d %0d %0d %0d\n", tick_pos, k,
                                    seq_notes[k*7 +: 7], seq_vels[k*7 +: 7]);
                end
            end
        end
    end

    task play_song(input [1:0] sel, input [255:0] path, input integer max_cycles);
        integer cycles;
        integer last_tick;
        begin
            $display("---- 播放 song_sel=%0d -> %0s ----", sel, path);
            on_count = 0; off_count = 0;
            slot_busy = 12'd0;
            song_sel = sel;
            run = 0;
            loop_en = 0;

            fd = $fopen(path, "w");
            if (!fd) begin
                $display("  [FAIL] 打不开 %0s", path);
                errors = errors + 1;
            end

            // 回曲首：restart 是单周期脉冲
            @(posedge clk); restart <= 1'b1;
            @(posedge clk); restart <= 1'b0;

            // 等状态机把 restart 处理完（含 tick 0 那批事件的提交）。
            // 这段时间 run 还是 0，走带不会前进，但 restart 分支照样跑。
            repeat (50) @(posedge clk);

            // 再放开走带
            run = 1;
            cycles = 0;
            last_tick = -1;
            while (!song_end && cycles < max_cycles) begin
                @(posedge clk);
                cycles = cycles + 1;
                if (tick_pos != last_tick) last_tick = tick_pos;
            end

            // 等最后一个音自然收音
            repeat (2000) @(posedge clk);

            if (fd) $fclose(fd);
            fd = 0;

            if (!song_end) begin
                $display("  [FAIL] 超过 %0d 拍还没到曲终", max_cycles);
                errors = errors + 1;
            end
            if (slot_busy != 12'd0) begin
                $display("  [FAIL] 曲终了还有槽位没释放：%b", slot_busy);
                errors = errors + 1;
            end
            if (seq_gate != 12'd0) begin
                $display("  [FAIL] 曲终了 seq_gate 不是 0：%b", seq_gate);
                errors = errors + 1;
            end
            $display("  %0d 次起音，%0d 次收音，末 tick=%0d，曲终=%0d",
                     on_count, off_count, tick_pos, song_end);
        end
    endtask

    // ---- 小检查：tick 0 的事件必须被处理 ----
    task check_tick0(input [1:0] sel);
        integer cycles;
        begin
            $display("---- tick 0 起音检查 song_sel=%0d ----", sel);
            song_sel = sel;
            run = 0;
            on_count = 0;
            fd = 0;
            @(posedge clk); restart <= 1'b1;
            @(posedge clk); restart <= 1'b0;
            // 不放开 run，让状态机把 tick 0 的事件提交完
            repeat (200) @(posedge clk);
            if (on_count == 0) begin
                $display("  [FAIL] tick 0 一个音都没起（旧播放器漏首批的经典症状）");
                errors = errors + 1;
            end else begin
                $display("  tick 0 起了 %0d 个音，tick_pos=%0d", on_count, tick_pos);
            end
            if (tick_pos !== 16'd0) begin
                $display("  [FAIL] restart 后 tick_pos 不是 0：%0d", tick_pos);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        if ($test$plusargs("dump")) begin
            $dumpfile("tb_poly_sequencer.vcd");
            $dumpvars(0, tb_poly_sequencer);
        end

        repeat (5) @(posedge clk);
        rst_n = 1;
        repeat (5) @(posedge clk);

        // 土耳其进行曲：1920 tick，120 BPM -> 每 tick 500 拍
        play_song(2'd0, "poly_seq_song0.txt", 1920 * 500 + 200000);
        // 出埃及记：2304 tick，96 BPM -> 每 tick 625 拍
        play_song(2'd1, "poly_seq_song1.txt", 2304 * 625 + 200000);

        // tick 0 首音：出埃及记 tick 0 有 4 个音同时起
        check_tick0(2'd1);

        if (errors == 0) $display("TB_POLY_SEQUENCER: PASS");
        else             $display("TB_POLY_SEQUENCER: FAIL (%0d)", errors);
        $finish;
    end

endmodule
