`timescale 1ns/1ps
// sequencer_core 的模块级 TB。
// sample_ce 每个时钟拉高一次，把 48 kHz 压缩成 50 MHz 采样，逻辑不变、仿真快 1000 倍。
// 校验：小星星前 14 个音的起始 tick 与键号、事件总数、曲终标志、restart 行为。
module tb_sequencer_core;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg sample_ce = 1'b0;
    reg run = 1'b0;
    reg restart = 1'b0;
    reg loop_en = 1'b0;
    // 曲目改版后小星星排到第 1 槽（槽 0 是茉莉花），下面的期望值仍是
    // 小星星的谱面，所以这里选 1。小星星本身没改动。
    reg [3:0] song_sel = 4'd1;

    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [15:0] tick_pos, ticks_to_next;
    wire [5:0]  beat_pos;
    wire [3:0]  next_key0, next_key1;
    wire        note_active, song_end;

    always #10 clk = ~clk;
    always @(posedge clk) sample_ce <= 1'b1;

    sequencer_core dut (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .song_sel(song_sel), .run(run), .restart(restart), .loop_en(loop_en),
        .seq_gate(seq_gate), .seq_on(seq_on), .seq_off(seq_off),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .tick_pos(tick_pos), .ticks_to_next(ticks_to_next),
        .beat_pos(beat_pos),
        .next_key0(next_key0), .next_key1(next_key1),
        .note_active(note_active), .song_end(song_end)
    );

    integer errors = 0;
    integer ev_count = 0;
    integer i;
    integer expected_tick [0:13];
    integer expected_key  [0:13];
    integer expected_note [0:13];

    initial begin
        // 小星星：曲首 1 拍前奏（48 tick），之后每拍 48 tick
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

    // 起音监视：打印并比对前 14 个音
    // sequencer_core 内部把起音脉冲晚一拍输出，和 seq_notes 的寄存器写对齐，
    // 所以这里在下降沿直接采样 seq_on / seq_notes 即可。
    integer k;

    always @(negedge clk) begin
        if (rst_n && (seq_on != 12'd0)) begin
            for (k = 0; k < 12; k = k + 1) begin
                if (seq_on[k]) begin
                    $display("  on  tick=%0d key=%0d note=%0d vel=%0d",
                             tick_pos, k, seq_notes[k*7 +: 7], seq_vels[k*7 +: 7]);
                    if (ev_count < 14) begin
                        if ((tick_pos !== expected_tick[ev_count]) ||
                            (k !== expected_key[ev_count]) ||
                            (seq_notes[k*7 +: 7] !== expected_note[ev_count][6:0])) begin
                            $display("  ** 第 %0d 个事件不符：期望 tick=%0d key=%0d note=%0d",
                                     ev_count, expected_tick[ev_count],
                                     expected_key[ev_count], expected_note[ev_count]);
                            errors = errors + 1;
                        end
                    end
                    ev_count = ev_count + 1;
                end
            end
        end
    end

    // 拍内位置：tick 95 应处在第 2 拍的最后一格（47），tick 96 回到 0
    reg beat_checked = 1'b0;
    always @(negedge clk) begin
        if (rst_n && !beat_checked && (tick_pos == 16'd95)) begin
            beat_checked = 1'b1;
            if (beat_pos !== 6'd47) begin
                $display("** tick=95 时 beat_pos 应为 47，实际 %0d", beat_pos);
                errors = errors + 1;
            end
        end
        if (rst_n && beat_checked && (tick_pos == 16'd96) && (beat_pos !== 6'd0)) begin
            $display("** tick=96 时 beat_pos 应回到 0，实际 %0d", beat_pos);
            errors = errors + 1;
        end
    end

    // 收音监视：只打印，便于看时长
    always @(negedge clk) begin
        if (rst_n && (seq_off != 12'd0)) begin
            for (k = 0; k < 12; k = k + 1)
                if (seq_off[k]) $display("  off tick=%0d key=%0d", tick_pos, k);
        end
    end

    initial begin
        repeat (20) @(posedge clk);
        rst_n <= 1'b0;
        repeat (4) @(posedge clk);
        rst_n <= 1'b1;
        repeat (10) @(posedge clk);

        // 预取后：第一个事件应在 48 tick 之后，键 0
        if (ticks_to_next !== 16'd48) begin
            $display("** ticks_to_next 复位后应为 48，实际 %0d", ticks_to_next);
            errors = errors + 1;
        end
        if (next_key0 !== 4'd0 || next_key1 !== 4'd0) begin
            $display("** next_key 复位后应为 0/0，实际 %0d/%0d", next_key0, next_key1);
            errors = errors + 1;
        end

        run <= 1'b1;

        // 跑到曲终
        wait (song_end === 1'b1);
        repeat (10) @(posedge clk);
        $display("曲终：tick=%0d，共 %0d 个起音事件", tick_pos, ev_count);
        if (ev_count !== 42) begin
            $display("** 事件数应为 42，实际 %0d", ev_count);
            errors = errors + 1;
        end
        if (seq_gate !== 12'd0) begin
            $display("** 曲终后不应还有按住的槽：%b", seq_gate);
            errors = errors + 1;
        end

        // restart：回到曲首，槽全清
        restart <= 1'b1;
        @(posedge clk);
        restart <= 1'b0;
        @(posedge clk);
        @(posedge clk);
        if (tick_pos !== 16'd0) begin
            $display("** restart 后 tick 应为 0，实际 %0d", tick_pos);
            errors = errors + 1;
        end
        if (seq_gate !== 12'd0) begin
            $display("** restart 后 gate 应清零，实际 %b", seq_gate);
            errors = errors + 1;
        end

        // 再跑一小段，确认从曲首重新开始
        ev_count = 0;
        wait (seq_on != 12'd0);
        if (tick_pos !== 16'd48) begin
            $display("** 重播第一个音应在 tick=48，实际 %0d", tick_pos);
            errors = errors + 1;
        end

        repeat (4) @(posedge clk);
        if (errors == 0) $display("ALL SEQUENCER TESTS PASSED");
        else             $display("SEQUENCER TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #200_000_000;
        $display("** 仿真超时");
        $finish;
    end
endmodule
