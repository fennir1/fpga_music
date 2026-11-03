`timescale 1ns/1ps
// ============================================================================
// tb_poly_playback_chain.v -- 播放器到声部分配器的整链核对
//
// 跑法（在 fpga_music/sim 下）：
//   iverilog -g2005 -s tb_poly_playback_chain -o tb_chain.vvp tb_poly_playback_chain.v \
//     ../src/sequencer/poly_sequencer.v ../src/sequencer/poly_song_rom.v \
//     ../src/sequencer/note_merge.v ../src/music_voice_allocator.v
//   vvp tb_chain.vvp
//   py tools/check_poly_chain.py
//
// 这一层要证明的不是"音符对"，而是三件下游的事：
//   1. music_voice_allocator 只有一个待处理事件槽，两次 event_valid 之间
//      必须够它跑完一整批（32 声部最坏 13*VOICE_COUNT+26 = 442 拍）。
//      本 TB 实测相邻批次的间隔，低于 442 就判失败。
//   2. 每个起音都必须真的换来一次 voice_trigger，不能在中途丢掉。
//   3. 曲终之后所有声部都要回到 gate=0。
//
// 触摸那一路全部接 0：这一段验的是自动播放独占时的行为，即交接说明里
// "复杂曲自动播放与手弹互斥"的那个状态。手弹互斥本身在顶层做。
//
// 包络用"松键后拖 300 拍"的简化模型，而不是直接跟 gate：
// 这样 allocator 会真的走到 tail 声部那条路径，不会因为包络立刻归零
// 而总是拿到 free 声部，测不到尾音抢占。
// ============================================================================
module tb_poly_playback_chain;

    localparam integer VOICE_COUNT = 32;
    localparam integer MAX_BATCH   = 13 * VOICE_COUNT + 26;   // 442

    reg         clk = 0;
    reg         rst_n = 0;
    reg         sample_ce = 1;
    reg  [1:0]  song_sel = 0;
    reg         run = 0;
    reg         restart = 0;
    reg         loop_en = 0;

    // ---- 播放器输出 ----
    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [11:0] guide_mask;
    wire [15:0] tick_pos;
    wire [5:0]  beat_pos;
    wire [15:0] ticks_to_next;
    wire [3:0]  next_key0, next_key1;
    wire [15:0] active_count;
    wire        song_end;

    poly_sequencer dut_seq (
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

    // ---- 触摸那一路：全 0（自动播放独占）----
    wire [11:0] mix_gate, mix_on;
    wire [83:0] mix_notes, mix_velocities;
    wire        mix_event_valid;

    note_merge dut_merge (
        .clk(clk), .rst_n(rst_n), .auto_play(1'b1),
        .key_gate(12'd0), .key_on(12'd0),
        .key_notes(84'd0), .key_velocities(84'd0),
        .key_event_valid(1'b0),
        .seq_gate(seq_gate), .seq_on(seq_on),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .mix_gate(mix_gate), .mix_on(mix_on),
        .mix_notes(mix_notes), .mix_velocities(mix_velocities),
        .mix_event_valid(mix_event_valid)
    );

    // ---- 包络：松键后拖 300 拍，逼 allocator 走 tail 声部 ----
    reg [VOICE_COUNT-1:0] env_active_r;
    reg [9:0] decay [0:VOICE_COUNT-1];
    integer ev;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            env_active_r <= 0;
            for (ev = 0; ev < VOICE_COUNT; ev = ev + 1) decay[ev] <= 10'd0;
        end else begin
            for (ev = 0; ev < VOICE_COUNT; ev = ev + 1) begin
                if (voice_gate[ev]) begin
                    env_active_r[ev] <= 1'b1;
                    decay[ev] <= 10'd300;
                end else if (decay[ev] != 10'd0) begin
                    decay[ev] <= decay[ev] - 10'd1;
                    env_active_r[ev] <= 1'b1;
                end else begin
                    env_active_r[ev] <= 1'b0;
                end
            end
        end
    end

    wire [VOICE_COUNT-1:0]    voice_gate, voice_trigger;
    wire [VOICE_COUNT*7-1:0]  voice_notes, voice_velocities;

    music_voice_allocator #(.VOICE_COUNT(VOICE_COUNT)) dut_alloc (
        .clk(clk), .rst_n(rst_n), .event_valid(mix_event_valid),
        .key_gate(mix_gate), .key_on(mix_on),
        .key_notes(mix_notes), .key_velocities(mix_velocities),
        .env_active(env_active_r),
        .voice_gate(voice_gate), .voice_trigger(voice_trigger),
        .voice_notes(voice_notes), .voice_velocities(voice_velocities)
    );

    always #5 clk = ~clk;   // 100 MHz 仿真时钟，只为跑得快

    // ------------------------------------------------------------------
    // 记录与不变量
    // ------------------------------------------------------------------
    integer fd;
    integer trig_count = 0;
    integer ev_batches = 0;
    integer errors = 0;
    integer cycle_no = 0;
    integer last_ev_cycle = -1;
    integer min_gap = 999999;

    reg [VOICE_COUNT-1:0] trig_d = 0;
    reg                   ev_d = 0;

    task fail(input [255:0] msg);
        begin
            errors = errors + 1;
            $display("  [FAIL] %0s (tick=%0d)", msg, tick_pos);
        end
    endtask

    always @(posedge clk) begin
        if (rst_n) begin
            cycle_no = cycle_no + 1;

            // 相邻批次的间隔：allocator 只有单槽，间隔不够就会丢事件
            if (mix_event_valid && !ev_d) begin
                if (last_ev_cycle >= 0) begin
                    if (cycle_no - last_ev_cycle < min_gap)
                        min_gap = cycle_no - last_ev_cycle;
                end
                last_ev_cycle = cycle_no;
                ev_batches = ev_batches + 1;
            end

            // 每次真实起音都要换来一个 voice_trigger
            for (ev = 0; ev < VOICE_COUNT; ev = ev + 1) begin
                if (voice_trigger[ev] && !trig_d[ev]) begin
                    trig_count = trig_count + 1;
                    if (fd) $fwrite(fd, "TRIG %0d %0d %0d\n", tick_pos,
                                    voice_notes[ev*7 +: 7], voice_velocities[ev*7 +: 7]);
                end
            end

            // 同一时刻同一个声部不能既起音又已经静音
            if ((voice_trigger & ~voice_gate) != 0)
                fail("voice_trigger 时 voice_gate 没拉高");
        end
        trig_d <= voice_trigger;
        ev_d   <= mix_event_valid;
    end

    task play_song(input [1:0] sel, input [255:0] path, input integer max_cycles);
        integer cycles;
        begin
            $display("---- 整链播放 song_sel=%0d -> %0s ----", sel, path);
            trig_count = 0; ev_batches = 0; min_gap = 999999;
            last_ev_cycle = -1;
            song_sel = sel;
            run = 0;
            loop_en = 0;

            fd = $fopen(path, "w");
            if (!fd) begin
                $display("  [FAIL] 打不开 %0s", path);
                errors = errors + 1;
            end

            @(posedge clk); restart <= 1'b1;
            @(posedge clk); restart <= 1'b0;
            // 等 restart 和 tick 0 那一批提交完，再放开走带
            repeat (50) @(posedge clk);

            run = 1;
            cycles = 0;
            while (!song_end && cycles < max_cycles) begin
                @(posedge clk);
                cycles = cycles + 1;
            end

            // 等最后一批释放走完（最长一批 442 拍，留足余量）
            repeat (4000) @(posedge clk);

            if (fd) $fclose(fd);
            fd = 0;

            if (!song_end) begin
                $display("  [FAIL] 超过 %0d 拍还没到曲终", max_cycles);
                errors = errors + 1;
            end
            if (voice_gate != 0) begin
                $display("  [FAIL] 曲终了还有声部没松：%b", voice_gate);
                errors = errors + 1;
            end
            if (min_gap < MAX_BATCH) begin
                $display("  [FAIL] 相邻批次只隔 %0d 拍，不够 allocator 跑完一批（%0d 拍）",
                         min_gap, MAX_BATCH);
                errors = errors + 1;
            end
            $display("  %0d 次起音，%0d 个 event_valid 批次，最小间隔 %0d 拍（下限 %0d）",
                     trig_count, ev_batches, min_gap, MAX_BATCH);
        end
    endtask

    initial begin
        if ($test$plusargs("dump")) begin
            $dumpfile("tb_poly_playback_chain.vcd");
            $dumpvars(0, tb_poly_playback_chain);
        end

        repeat (5) @(posedge clk);
        rst_n = 1;
        repeat (5) @(posedge clk);

        play_song(2'd0, "poly_chain_song0.txt", 1920 * 500 + 200000);
        play_song(2'd1, "poly_chain_song1.txt", 2304 * 625 + 200000);

        if (errors == 0) $display("TB_POLY_PLAYBACK_CHAIN: PASS");
        else             $display("TB_POLY_PLAYBACK_CHAIN: FAIL (%0d)", errors);
        $finish;
    end

endmodule
