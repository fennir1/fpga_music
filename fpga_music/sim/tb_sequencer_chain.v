`timescale 1ns/1ps
// 端到端：sequencer_core -> note_merge -> （模拟 allocator 的取指）+ led_guide。
// 检验三件事：音序器的音高/键号能原样到达 allocator 接口；note_merge 不丢事件；
// LED 指引的绿灯位置和正在发声的键一致。
module tb_sequencer_chain;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg sample_ce = 1'b0;

    always #10 clk = ~clk;
    always @(posedge clk) sample_ce <= 1'b1;

    // ---- sequencer_core ----
    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [15:0] tick_pos, ticks_to_next;
    wire [5:0]  beat_pos;
    wire [3:0]  next_key0, next_key1;
    wire        note_active, song_end;

    sequencer_core dut_seq (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        // 曲目改版后小星星排到第 1 槽（槽 0 是茉莉花）；下面的期望值是小星星的
        .song_sel(4'd1), .run(1'b1), .restart(1'b0), .loop_en(1'b0),
        .seq_gate(seq_gate), .seq_on(seq_on), .seq_off(seq_off),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .tick_pos(tick_pos), .beat_pos(beat_pos), .ticks_to_next(ticks_to_next),
        .next_key0(next_key0), .next_key1(next_key1),
        .note_active(note_active), .song_end(song_end)
    );

    // ---- note_merge：触摸全关，自动演奏常开 ----
    wire [11:0] mix_gate, mix_on;
    wire [83:0] mix_notes, mix_velocities;
    wire        mix_event_valid;

    note_merge dut_merge (
        .clk(clk), .rst_n(rst_n), .auto_play(1'b1),
        .key_gate(12'd0), .key_on(12'd0),
        .key_notes(84'd0), .key_velocities(84'd0), .key_event_valid(1'b0),
        .seq_gate(seq_gate), .seq_on(seq_on),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .mix_gate(mix_gate), .mix_on(mix_on),
        .mix_notes(mix_notes), .mix_velocities(mix_velocities),
        .mix_event_valid(mix_event_valid)
    );

    // ---- led_guide：看绿灯 ----
    wire [13*24-1:0] frame;
    led_guide #(.PIXELS(13)) dut_led (
        .clk(clk), .rst_n(rst_n), .auto_play(1'b1), .status_grb(24'd0),
        .key_gate(12'd0), .seq_gate(seq_gate), .seq_vels(seq_vels),
        .next_key0(next_key0), .next_key1(next_key1),
        .ticks_to_next(ticks_to_next), .beat_pos(beat_pos),
        .frame(frame)
    );

    integer errors = 0;
    integer ev_count = 0;
    integer k;
    integer expected_tick [0:13];
    integer expected_key  [0:13];
    integer expected_note [0:13];

    initial begin
        expected_tick[0]  =  48; expected_key[0]  = 0; expected_note[0]  = 60;
        expected_tick[1]  =  96; expected_key[1]  = 0; expected_note[1]  = 60;
        expected_tick[2]  = 144; expected_key[2]  = 7; expected_note[2]  = 67;
        expected_tick[3]  = 192; expected_key[3]  = 7; expected_note[3]  = 67;
        expected_tick[4]  = 240; expected_key[4]  = 9; expected_note[4]  = 69;
        expected_tick[5]  = 288; expected_key[5]  = 9; expected_note[5]  = 69;
        expected_tick[6]  = 336; expected_key[6]  = 7; expected_note[6]  = 67;
        expected_tick[7]  = 432; expected_key[7]  = 5; expected_note[7]  = 65;
        expected_tick[8]  = 480; expected_key[8]  = 5; expected_note[8]  = 65;
        expected_tick[9]  = 528; expected_key[9]  = 4; expected_note[9]  = 64;
        expected_tick[10] = 576; expected_key[10] = 4; expected_note[10] = 64;
        expected_tick[11] = 624; expected_key[11] = 2; expected_note[11] = 62;
        expected_tick[12] = 672; expected_key[12] = 2; expected_note[12] = 62;
        expected_tick[13] = 720; expected_key[13] = 0; expected_note[13] = 60;
    end

    // 模拟 allocator：看到 mix_on 就把整批缓存下来
    wire [11:0] cap_on;
    assign cap_on = mix_on;

    always @(negedge clk) begin
        if (rst_n && (cap_on != 12'd0)) begin
            for (k = 0; k < 12; k = k + 1) begin
                if (cap_on[k]) begin
                    if (ev_count < 14) begin
                        if ((tick_pos !== expected_tick[ev_count]) ||
                            (k !== expected_key[ev_count]) ||
                            (mix_notes[k*7 +: 7] !== expected_note[ev_count][6:0]) ||
                            (mix_gate[k] !== 1'b1)) begin
                            $display("** 第 %0d 个事件不符：期望 tick=%0d key=%0d note=%0d gate=1，实际 tick=%0d key=%0d note=%0d gate=%b",
                                     ev_count, expected_tick[ev_count], expected_key[ev_count],
                                     expected_note[ev_count], tick_pos, k,
                                     mix_notes[k*7 +: 7], mix_gate[k]);
                            errors = errors + 1;
                        end
                        if (frame[(k+1)*24 +: 24] === 24'h000000) begin
                            $display("** 第 %0d 个事件：键 %0d 的指引灯没亮", ev_count, k);
                            errors = errors + 1;
                        end
                    end
                    ev_count = ev_count + 1;
                end
            end
        end
    end

    initial begin
        repeat (8) @(posedge clk);
        rst_n <= 1'b1;

        // 跑到曲终
        wait (song_end === 1'b1);
        repeat (10) @(posedge clk);

        $display("曲终：tick=%0d，共 %0d 个起音事件", tick_pos, ev_count);
        if (ev_count !== 42) begin
            $display("** 事件数应为 42，实际 %0d", ev_count);
            errors = errors + 1;
        end
        if (mix_gate !== 12'd0) begin
            $display("** 曲终后 mix_gate 应清零，实际 %b", mix_gate);
            errors = errors + 1;
        end
        if (frame[13*24-1 : 24] !== 288'd0) begin
            $display("** 曲终后 12 个键灯应全灭");
            errors = errors + 1;
        end

        if (errors == 0) $display("ALL SEQUENCER_CHAIN TESTS PASSED");
        else             $display("SEQUENCER_CHAIN TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #200_000_000;
        $display("** 仿真超时");
        $finish;
    end
endmodule
