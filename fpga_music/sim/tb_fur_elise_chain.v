`timescale 1ns/1ps
// 第 4 首（致爱丽丝）的端到端检查：
// 音序器按谱读出 41 个事件（主题→琶音→主题→琶音→主题收尾），键号/音高/起点
// 必须和 song 文件一致，对应键的指引灯必须亮。
// 这条 TB 专门盯"旋律下移 5 个半音、琶音留在原调"这种混合移调，
// 生成器算错或谱子写错都会在这里暴露。
module tb_fur_elise_chain;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg sample_ce = 1'b0;

    always #10 clk = ~clk;
    always @(posedge clk) sample_ce <= 1'b1;

    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [15:0] tick_pos, ticks_to_next;
    wire [5:0]  beat_pos;
    wire [3:0]  next_key0, next_key1;
    wire        note_active, song_end;

    sequencer_core dut_seq (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .song_sel(4'd3), .run(1'b1), .restart(1'b0), .loop_en(1'b0),
        .seq_gate(seq_gate), .seq_on(seq_on), .seq_off(seq_off),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .tick_pos(tick_pos), .beat_pos(beat_pos), .ticks_to_next(ticks_to_next),
        .next_key0(next_key0), .next_key1(next_key1),
        .note_active(note_active), .song_end(song_end)
    );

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

    wire [13*24-1:0] frame;
    led_guide #(.PIXELS(13)) dut_led (
        .clk(clk), .rst_n(rst_n), .auto_play(1'b1), .status_grb(24'd0),
        .key_gate(12'd0), .seq_gate(seq_gate), .seq_vels(seq_vels),
        .next_key0(next_key0), .next_key1(next_key1),
        .ticks_to_next(ticks_to_next), .beat_pos(beat_pos),
        .frame(frame)
    );

    localparam EVENTS = 41;
    integer exp_key  [0:EVENTS-1];
    integer exp_dur  [0:EVENTS-1];
    integer exp_tick [0:EVENTS-1];
    integer errors = 0;
    integer ev_count = 0;
    integer k, i;

    initial begin
        // ---- 第 1 段 ----
        // 主题：B4 A#4 B4 A#4 B4 F#4 A4 G4 E4（原谱 E5 D#5 E5 D#5 E5 B4 D5 C5 A4 下移 5 个半音）
        exp_key[0] = 11; exp_key[1] = 10; exp_key[2] = 11; exp_key[3] = 10;
        exp_key[4] = 11; exp_key[5] = 6;  exp_key[6] = 9;  exp_key[7] = 7;
        exp_key[8] = 4;
        for (i = 0; i < 9; i = i + 1) exp_dur[i] = 12;
        exp_dur[8] = 48;
        // 琶音 1：C4 E4 A4 B4（原调，落在低音区）
        exp_key[9] = 0;  exp_key[10] = 4; exp_key[11] = 9;  exp_key[12] = 11;
        exp_dur[9] = 12; exp_dur[10] = 12; exp_dur[11] = 12; exp_dur[12] = 36;
        // 琶音 2：E4 G#4 B4（原谱是 E4 G#4 B4 C5，C5 超出 B4 略去）
        exp_key[13] = 4; exp_key[14] = 8; exp_key[15] = 11;
        exp_dur[13] = 12; exp_dur[14] = 12; exp_dur[15] = 48;

        // ---- 第 2 段：主题 + 琶音 1 + 下行琶音 ----
        for (i = 0; i < 16; i = i + 1) begin
            exp_key[16 + i] = exp_key[i];
            exp_dur[16 + i] = exp_dur[i];
        end
        // 下行琶音：E4 B4 A4（原谱 E4 C5 B4 A4，C5 略去）
        exp_key[29] = 4; exp_key[30] = 11; exp_key[31] = 9;
        exp_dur[29] = 12; exp_dur[30] = 12; exp_dur[31] = 48;

        // ---- 第 3 段：主题收尾，最后一个音拖 2 拍 ----
        for (i = 0; i < 9; i = i + 1) begin
            exp_key[32 + i] = exp_key[i];
            exp_dur[32 + i] = exp_dur[i];
        end
        exp_dur[40] = 96;

        // tick 由时长累加，曲首 1 拍前奏
        exp_tick[0] = 48;
        for (i = 1; i < EVENTS; i = i + 1)
            exp_tick[i] = exp_tick[i - 1] + exp_dur[i - 1];
    end

    always @(negedge clk) begin
        if (rst_n && (mix_on != 12'd0)) begin
            for (k = 0; k < 12; k = k + 1) begin
                if (mix_on[k]) begin
                    if (ev_count < EVENTS) begin
                        if (k !== exp_key[ev_count]) begin
                            $display("** 第 %0d 个事件键号错：期望 %0d，实际 %0d",
                                     ev_count, exp_key[ev_count], k);
                            errors = errors + 1;
                        end
                        if (tick_pos !== exp_tick[ev_count]) begin
                            $display("** 第 %0d 个事件起点错：期望 tick %0d，实际 %0d",
                                     ev_count, exp_tick[ev_count], tick_pos);
                            errors = errors + 1;
                        end
                        if (mix_notes[k*7 +: 7] !== (exp_key[ev_count] + 60)) begin
                            $display("** 第 %0d 个事件音高错：期望 %0d，实际 %0d",
                                     ev_count, exp_key[ev_count] + 60, mix_notes[k*7 +: 7]);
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

        wait (song_end === 1'b1);
        repeat (10) @(posedge clk);

        $display("曲终：tick=%0d，共 %0d 个起音事件", tick_pos, ev_count);
        if (ev_count !== EVENTS) begin
            $display("** 事件数应为 %0d，实际 %0d", EVENTS, ev_count);
            errors = errors + 1;
        end
        // 曲长 816 tick；走带比最后一个音多走 1 tick 才发现曲终
        if (tick_pos !== 817) begin
            $display("** 曲终 tick 应为 817，实际 %0d", tick_pos);
            errors = errors + 1;
        end

        if (errors == 0) $display("ALL FUR_ELISE_CHAIN TESTS PASSED");
        else             $display("FUR_ELISE_CHAIN TESTS FAILED: %0d 处", errors);
        $finish;
    end

    initial begin
        #200_000_000;
        $display("** 仿真超时");
        $finish;
    end
endmodule
