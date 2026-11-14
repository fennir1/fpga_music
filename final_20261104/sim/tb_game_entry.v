`timescale 1ns/1ps
// 验证：game_key_entry 长按只翻一次 + feature_hub 板上启动 -> game_core 判定推进 -> 停止
module tb_game_entry;
    reg clk=0, rst_n=0;
    always #5 clk=~clk;

    // ---- 1. game_key_entry ----
    reg key_held=0, entry_en=1;
    wire pulse;
    game_key_entry #(.HOLD_CYCLES(20)) u_key (
        .clk(clk), .rst_n(rst_n), .key_held(key_held),
        .entry_enable(entry_en), .toggle_pulse(pulse));

    integer pulses=0;
    always @(negedge clk) if (pulse) pulses = pulses + 1;

    // ---- 2. feature_hub ----
    reg sample_ce=0, ce_phase=0;
    always @(posedge clk) begin ce_phase<=~ce_phase; sample_ce<=ce_phase; end

    reg test_mode=0;
    reg [11:0] physical_on=0;
    reg [83:0] key_notes, vels;
    reg local_start=0, local_stop=0;
    wire game_running, game_finished, cmd_claim, cmd_ready, custom_valid, load_error;
    wire [11:0] guide_mask;
    wire [3:0] guide_next_key;
    wire [15:0] guide_ticks;
    wire [5:0] guide_beat;
    wire [7:0] g_index, g_count;
    wire [1:0] g_song;
    wire [6:0] g_pitch;
    wire [15:0] g_start;
    wire [7:0] g_dur;
    wire [1:0] perf_mode;
    wire gh,gw,gm;
    wire [7:0] rgate,ron,roff;
    wire [55:0] rn,rv;
    wire rto, dv;
    wire signed [15:0] ds;
    wire [2:0] da;
    wire txv, txb; wire [7:0] txd;

    feature_hub #(.REMOTE_DRUM_ENABLE(0)) u_hub (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .cmd_valid(1'b0), .parse_ok(1'b1), .test_mode(test_mode), .playback_running(1'b0),
        .cmd_code(32'd0), .arg_count(3'd0), .a0(16'd0), .a1(16'd0), .a2(16'd0), .a3(16'd0),
        .cmd_claim(cmd_claim), .cmd_ready(cmd_ready),
        .physical_on(physical_on), .physical_pad_on(3'd0),
        .effective_key_notes(key_notes), .physical_velocities(vels),
        .load_begin(1'b0), .load_write(1'b0), .load_commit(1'b0),
        .load_count(8'd0), .load_addr(8'd0), .load_fpt(16'd0), .load_start(16'd0),
        .load_duration(8'd0), .load_pitch(7'd0),
        .custom_valid(custom_valid), .load_error(load_error),
        .performance_mode(perf_mode),
        .game_running(game_running), .game_finished(game_finished),
        .guide_mask(guide_mask), .guide_next_key(guide_next_key),
        .guide_ticks_to_target(guide_ticks), .guide_beat(guide_beat),
        .local_game_start(local_start), .local_game_stop(local_stop),
        .game_index(g_index), .game_count(g_count), .game_song_id(g_song),
        .game_target_pitch(g_pitch), .game_target_start(g_start),
        .game_target_duration(g_dur),
        .game_hit(gh), .game_wrong(gw), .game_miss(gm),
        .remote_gate(rgate), .remote_on(ron), .remote_off(roff),
        .remote_notes(rn), .remote_velocities(rv), .remote_timed_out(rto),
        .drum_sample(ds), .drum_valid(dv), .drum_active(da),
        .tx_ready(1'b1), .tx_valid(txv), .tx_data(txd), .tx_busy(txb));

    integer bad=0, k;
    task chk(input c, input [8*64-1:0] w);
        begin if(c) $display("ok   %0s",w);
              else begin $display("FAIL %0s",w); bad=bad+1; end end
    endtask
    task press(input integer kk);
        begin physical_on = 12'h1<<kk; repeat(6) @(negedge clk); physical_on=0;
              repeat(6) @(negedge clk); end
    endtask

    initial begin
        for (k=0;k<12;k=k+1) begin
            key_notes[k*7 +: 7] = 60+k;
            vels[k*7 +: 7] = 96;
        end
        repeat(4) @(negedge clk); rst_n=1; repeat(4) @(negedge clk);

        // --- game_key_entry ---
        @(negedge clk); key_held=1;
        repeat(15) @(negedge clk);
        chk(pulses===0, "no pulse before hold expires");
        repeat(10) @(negedge clk);
        chk(pulses===1, "exactly one pulse at hold expiry");
        repeat(60) @(negedge clk);
        chk(pulses===1, "held key does not retrigger");
        @(negedge clk); key_held=0; repeat(4) @(negedge clk);
        @(negedge clk); key_held=1; repeat(30) @(negedge clk);
        chk(pulses===2, "second hold pulses again");
        @(negedge clk); key_held=0; repeat(4) @(negedge clk);
        @(negedge clk); entry_en=0; key_held=1; repeat(40) @(negedge clk);
        chk(pulses===2, "entry_enable=0 blocks the pulse");
        @(negedge clk); key_held=0; entry_en=1; repeat(4) @(negedge clk);

        // --- feature_hub local start ---
        chk(game_running===1'b0, "idle before start");
        @(negedge clk); local_start=1; @(negedge clk); local_start=0;
        repeat(6) @(negedge clk);
        chk(game_running===1'b1, "local start runs the game");
        chk(g_song===2'd0, "local start picks built-in song 0");
        chk(g_count===8'd12, "song 0 has 12 notes");
        repeat(10) @(negedge clk);
        chk(g_pitch===7'd60, "first target is C4 (60)");
        chk(g_start===16'd48, "first target starts at tick 48");
        chk(guide_mask===12'h001, "target key 0 highlighted");

        // --- 等到第一个目标的时刻 ---
        k=0;
        while (guide_ticks!==16'd0 && k<200000) begin @(negedge clk); k=k+1; end
        $display("     waited %0d cycles for tick 48", k);
        chk(guide_ticks===16'd0, "reached the first target tick");
        chk(g_index===8'd0, "index still 0 before press");

        // --- 弹对推进 ---
        press(0);
        repeat(6) @(negedge clk);
        chk(g_index===8'd1, "correct key advances index to 1");
        chk(g_pitch===7'd62, "next target is D4 (62)");
        chk(guide_mask===12'h004, "target key 2 highlighted");

        // --- 弹错不推进 ---
        press(9);
        repeat(6) @(negedge clk);
        chk(g_index===8'd1, "wrong key does not advance");

        // --- 停止 ---
        @(negedge clk); local_stop=1; @(negedge clk); local_stop=0;
        repeat(6) @(negedge clk);
        chk(game_running===1'b0, "local stop ends the game");
        chk(guide_mask===12'd0, "guide mask clears when stopped");

        // --- 测试模式中不许启动 ---
        test_mode=1; repeat(4) @(negedge clk);
        @(negedge clk); local_start=1; @(negedge clk); local_start=0;
        repeat(8) @(negedge clk);
        chk(game_running===1'b0, "test mode blocks local start");
        test_mode=0;

        if (bad==0) $display("PASS"); else $display("FAIL %0d", bad);
        $finish;
    end
endmodule
