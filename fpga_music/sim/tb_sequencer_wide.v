`timescale 1ns/1ps
// ============================================================================
// tb_sequencer_wide.v -- 跨八度走带：音高撒在 C4/E5/A3/B4/C5/A4 三个八度上
//
// 只用 sim/song_rom_wide.v 里的合成曲库，验证：
//   - 槽位 = 音名（note%12），同一音名的 C5 和 C4 落在同一个槽（0 号）
//   - 八度输出 = floor(note/12)-5，E5 是 +1，A3 是 -1
//   - cur_note / cur_octave 在起音时同步更新
//   - 越界音高不会把走带卡住（song_end 正常）
//
// 编译：iverilog -g2005 -o tb_w.vvp tb_sequencer_wide.v song_rom_wide.v \
//         ../src/sequencer/sequencer_core.v ../src/sequencer/note_map.v
// ============================================================================
module tb_sequencer_wide;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg sample_ce = 1'b0;
    reg run = 1'b0;

    always #10 clk = ~clk;
    always @(posedge clk) sample_ce <= 1'b1;

    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [15:0] tick_pos, ticks_to_next;
    wire [5:0]  beat_pos;
    wire [3:0]  next_key0, next_key1;
    wire [6:0]  next_note0, next_note1, cur_note;
    wire signed [4:0] next_octave0, next_octave1, cur_octave;
    wire        note_active, song_end;

    sequencer_core dut (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .song_sel(4'd0), .run(run), .restart(1'b0), .loop_en(1'b0),
        .seq_gate(seq_gate), .seq_on(seq_on), .seq_off(seq_off),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .tick_pos(tick_pos), .beat_pos(beat_pos), .ticks_to_next(ticks_to_next),
        .next_key0(next_key0), .next_key1(next_key1),
        .next_note0(next_note0), .next_note1(next_note1),
        .next_octave0(next_octave0), .next_octave1(next_octave1),
        .cur_note(cur_note), .cur_octave(cur_octave),
        .note_active(note_active), .song_end(song_end)
    );

    integer errors = 0;
    integer idx = 0;
    integer k;
    integer exp_tick [0:5];
    integer exp_slot [0:5];
    integer exp_note [0:5];

    initial begin
        exp_tick[0] =  48; exp_slot[0] =  0; exp_note[0] = 60;  // C4
        exp_tick[1] =  96; exp_slot[1] =  4; exp_note[1] = 76;  // E5
        exp_tick[2] = 144; exp_slot[2] =  9; exp_note[2] = 57;  // A3
        exp_tick[3] = 192; exp_slot[3] = 11; exp_note[3] = 71;  // B4
        exp_tick[4] = 240; exp_slot[4] =  0; exp_note[4] = 72;  // C5
        exp_tick[5] = 288; exp_slot[5] =  9; exp_note[5] = 69;  // A4
    end

    // 起音监视：槽位、音高、八度三项一起查
    always @(negedge clk) begin
        if (rst_n && (seq_on != 12'd0)) begin
            for (k = 0; k < 12; k = k + 1) begin
                if (seq_on[k]) begin
                    $display("  on  tick=%0d slot=%0d note=%0d octave=%+0d",
                             tick_pos, k, seq_notes[k*7 +: 7], cur_octave);
                    if (idx < 6) begin
                        if (tick_pos !== exp_tick[idx]) begin
                            $display("  ** 第 %0d 个音起点 %0d，期望 %0d",
                                     idx, tick_pos, exp_tick[idx]);
                            errors = errors + 1;
                        end
                        if (k !== exp_slot[idx]) begin
                            $display("  ** 第 %0d 个音槽位 %0d，期望 %0d",
                                     idx, k, exp_slot[idx]);
                            errors = errors + 1;
                        end
                        if (seq_notes[k*7 +: 7] !== exp_note[idx][6:0]) begin
                            $display("  ** 第 %0d 个音音高 %0d，期望 %0d",
                                     idx, seq_notes[k*7 +: 7], exp_note[idx]);
                            errors = errors + 1;
                        end
                        if ($signed(cur_octave) !== (exp_note[idx] / 12 - 5)) begin
                            $display("  ** 第 %0d 个音八度 %+0d，期望 %+0d",
                                     idx, cur_octave, exp_note[idx]/12 - 5);
                            errors = errors + 1;
                        end
                        if (cur_note !== exp_note[idx][6:0]) begin
                            $display("  ** cur_note=%0d，期望 %0d", cur_note, exp_note[idx]);
                            errors = errors + 1;
                        end
                    end else begin
                        $display("  ** 多出第 %0d 个起音", idx);
                        errors = errors + 1;
                    end
                    idx = idx + 1;
                end
            end
        end
    end

    // 预告输出：第一个音起音前应停在 slot0/八度 0，第二个音预告 E5（slot4/+1）
    reg looked = 1'b0;
    always @(negedge clk) begin
        if (rst_n && !looked && (tick_pos == 16'd70)) begin
            looked = 1'b1;
            if (next_key0 !== 4'd4 || $signed(next_octave0) !== 5'sd1 || next_note0 !== 7'd76) begin
                $display("** tick=70 预告应为 E5 slot4/+1，实际 slot=%0d oct=%+0d note=%0d",
                         next_key0, next_octave0, next_note0);
                errors = errors + 1;
            end
        end
    end

    initial begin
        repeat (20) @(posedge clk);
        rst_n <= 1'b1;
        repeat (10) @(posedge clk);
        run <= 1'b1;

        wait (song_end === 1'b1);
        repeat (10) @(posedge clk);

        if (idx !== 6) begin
            $display("** 起音次数 %0d，期望 6", idx);
            errors = errors + 1;
        end
        if (errors == 0) $display("ALL WIDE-RANGE SEQUENCER TESTS PASSED");
        else             $display("WIDE-RANGE TESTS FAILED: %0d 处", errors);
        $finish;
    end
endmodule
