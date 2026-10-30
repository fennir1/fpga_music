`timescale 1ns/1ps
// 第 4 首（致爱丽丝）的端到端检查：
// 音序器按谱读出 63 个事件（A 段一遍 → 第 9–12 小节过渡 → 主题再现 → 收 A4），
// 键号/音高/起点必须和 song 文件一致，对应键的指引灯必须亮。
//
// 2026-10-30 第四版：曲子从 120 个事件砍到 63 个，去掉 A 段的第二遍和 F 大调对比段。
// 期望表是直接从 songs/04_fur_elise.song 用 song2rom.parse_song 导出来的，
// 和 ROM 里的数据同源，改谱时一起重导（生成脚本见工具目录）。
//
// 这条 TB 专门盯"高音区旋律 + 低音区琶音混在一条单声部线里"的跨界情况：
// 音高跨 C4..E6（60..88），键号一律取 note%12，音高直接比绝对 MIDI。
// E6（88）是第 12 小节的高潮音，也是全曲最高音，7 位音高字段刚好装得下。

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

    localparam EVENTS   = 66;
    localparam SONG_LEN = 1224;   // 含曲首 1 拍前奏

    integer exp_note [0:EVENTS-1];  // 绝对 MIDI
    integer exp_dur  [0:EVENTS-1];  // 时长 tick
    integer exp_key  [0:EVENTS-1];  // note%12
    integer exp_tick [0:EVENTS-1];  // 起点 tick

    integer errors = 0;
    integer ev_count = 0;
    integer k, i;

    initial begin
        // ---- A 段（第 1–8 小节）：主题 → 琶音 → 琶音 → 主题 → 琶音 → 下行琶音 ----
        exp_note[  0] =  76; exp_dur[  0] =  12; exp_tick[  0] =   48;  // E5
        exp_note[  1] =  75; exp_dur[  1] =  12; exp_tick[  1] =   60;  // D#5
        exp_note[  2] =  76; exp_dur[  2] =  12; exp_tick[  2] =   72;  // E5
        exp_note[  3] =  75; exp_dur[  3] =  12; exp_tick[  3] =   84;  // D#5
        exp_note[  4] =  76; exp_dur[  4] =  12; exp_tick[  4] =   96;  // E5
        exp_note[  5] =  71; exp_dur[  5] =  12; exp_tick[  5] =  108;  // B4
        exp_note[  6] =  74; exp_dur[  6] =  12; exp_tick[  6] =  120;  // D5
        exp_note[  7] =  72; exp_dur[  7] =  12; exp_tick[  7] =  132;  // C5
        exp_note[  8] =  69; exp_dur[  8] =  48; exp_tick[  8] =  144;  // A4
        exp_note[  9] =  60; exp_dur[  9] =  12; exp_tick[  9] =  192;  // C4 琶音
        exp_note[ 10] =  64; exp_dur[ 10] =  12; exp_tick[ 10] =  204;  // E4
        exp_note[ 11] =  69; exp_dur[ 11] =  12; exp_tick[ 11] =  216;  // A4
        exp_note[ 12] =  71; exp_dur[ 12] =  36; exp_tick[ 12] =  228;  // B4
        exp_note[ 13] =  64; exp_dur[ 13] =  12; exp_tick[ 13] =  264;  // E4 G#4 B4 C5
        exp_note[ 14] =  68; exp_dur[ 14] =  12; exp_tick[ 14] =  276;
        exp_note[ 15] =  71; exp_dur[ 15] =  12; exp_tick[ 15] =  288;
        exp_note[ 16] =  72; exp_dur[ 16] =  36; exp_tick[ 16] =  300;
        exp_note[ 17] =  76; exp_dur[ 17] =  12; exp_tick[ 17] =  336;  // 主题（第 5 小节）
        exp_note[ 18] =  75; exp_dur[ 18] =  12; exp_tick[ 18] =  348;
        exp_note[ 19] =  76; exp_dur[ 19] =  12; exp_tick[ 19] =  360;
        exp_note[ 20] =  75; exp_dur[ 20] =  12; exp_tick[ 20] =  372;
        exp_note[ 21] =  76; exp_dur[ 21] =  12; exp_tick[ 21] =  384;
        exp_note[ 22] =  71; exp_dur[ 22] =  12; exp_tick[ 22] =  396;
        exp_note[ 23] =  74; exp_dur[ 23] =  12; exp_tick[ 23] =  408;
        exp_note[ 24] =  72; exp_dur[ 24] =  12; exp_tick[ 24] =  420;
        exp_note[ 25] =  69; exp_dur[ 25] =  48; exp_tick[ 25] =  432;
        exp_note[ 26] =  60; exp_dur[ 26] =  12; exp_tick[ 26] =  480;
        exp_note[ 27] =  64; exp_dur[ 27] =  12; exp_tick[ 27] =  492;
        exp_note[ 28] =  69; exp_dur[ 28] =  12; exp_tick[ 28] =  504;
        exp_note[ 29] =  71; exp_dur[ 29] =  36; exp_tick[ 29] =  516;
        exp_note[ 30] =  64; exp_dur[ 30] =  12; exp_tick[ 30] =  552;  // 下行琶音 E4 C5 B4 A4
        exp_note[ 31] =  72; exp_dur[ 31] =  12; exp_tick[ 31] =  564;
        exp_note[ 32] =  71; exp_dur[ 32] =  12; exp_tick[ 32] =  576;
        exp_note[ 33] =  69; exp_dur[ 33] =  36; exp_tick[ 33] =  588;

        // ---- 引子 xi do re（谱面第 8 小节第二结尾 b'[c'' d'']），进 B 段的 E5 ----
        exp_note[ 34] =  71; exp_dur[ 34] =  12; exp_tick[ 34] =  624;  // B4
        exp_note[ 35] =  72; exp_dur[ 35] =  12; exp_tick[ 35] =  636;  // C5
        exp_note[ 36] =  74; exp_dur[ 36] =  12; exp_tick[ 36] =  648;  // D5

        // ---- B 段（第 9–11 小节）：xi do re mi / sol fa mi re / fa mi re do / mi re do xi ----
        exp_note[ 37] =  76; exp_dur[ 37] =  36; exp_tick[ 37] =  660;  // E5 长音，G4 F5 E5
        exp_note[ 38] =  67; exp_dur[ 38] =  12; exp_tick[ 38] =  696;
        exp_note[ 39] =  77; exp_dur[ 39] =  12; exp_tick[ 39] =  708;
        exp_note[ 40] =  76; exp_dur[ 40] =  12; exp_tick[ 40] =  720;
        exp_note[ 41] =  74; exp_dur[ 41] =  36; exp_tick[ 41] =  732;  // D5 长音，F4 E5 D5
        exp_note[ 42] =  65; exp_dur[ 42] =  12; exp_tick[ 42] =  768;
        exp_note[ 43] =  76; exp_dur[ 43] =  12; exp_tick[ 43] =  780;
        exp_note[ 44] =  74; exp_dur[ 44] =  12; exp_tick[ 44] =  792;
        exp_note[ 45] =  72; exp_dur[ 45] =  36; exp_tick[ 45] =  804;  // C5 长音，E4 D5 C5
        exp_note[ 46] =  64; exp_dur[ 46] =  12; exp_tick[ 46] =  840;
        exp_note[ 47] =  74; exp_dur[ 47] =  12; exp_tick[ 47] =  852;
        exp_note[ 48] =  72; exp_dur[ 48] =  12; exp_tick[ 48] =  864;

        // ---- 第 12 小节：B4 起，冲到 E6，再落 D#5 ----
        exp_note[ 49] =  71; exp_dur[ 49] =  24; exp_tick[ 49] =  876;
        exp_note[ 50] =  64; exp_dur[ 50] =  12; exp_tick[ 50] =  900;
        exp_note[ 51] =  76; exp_dur[ 51] =  12; exp_tick[ 51] =  912;
        exp_note[ 52] =  76; exp_dur[ 52] =  24; exp_tick[ 52] =  924;
        exp_note[ 53] =  88; exp_dur[ 53] =  24; exp_tick[ 53] =  948;  // E6，全曲最高音
        exp_note[ 54] =  75; exp_dur[ 54] =  24; exp_tick[ 54] =  972;

        // ---- A' 段（第 13–15 小节）：主题绕回来 ----
        exp_note[ 55] =  76; exp_dur[ 55] =  24; exp_tick[ 55] =  996;
        exp_note[ 56] =  75; exp_dur[ 56] =  12; exp_tick[ 56] = 1020;
        exp_note[ 57] =  76; exp_dur[ 57] =  12; exp_tick[ 57] = 1032;
        exp_note[ 58] =  75; exp_dur[ 58] =  24; exp_tick[ 58] = 1044;
        exp_note[ 59] =  76; exp_dur[ 59] =  12; exp_tick[ 59] = 1068;  // E5 D#5 E5 B4 D5 C5
        exp_note[ 60] =  75; exp_dur[ 60] =  12; exp_tick[ 60] = 1080;
        exp_note[ 61] =  76; exp_dur[ 61] =  12; exp_tick[ 61] = 1092;
        exp_note[ 62] =  71; exp_dur[ 62] =  12; exp_tick[ 62] = 1104;
        exp_note[ 63] =  74; exp_dur[ 63] =  12; exp_tick[ 63] = 1116;
        exp_note[ 64] =  72; exp_dur[ 64] =  24; exp_tick[ 64] = 1128;
        exp_note[ 65] =  69; exp_dur[ 65] =  72; exp_tick[ 65] = 1152;  // A4 收住

        // 键号取音名
        for (i = 0; i < EVENTS; i = i + 1) exp_key[i] = exp_note[i] % 12;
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
                        if (mix_notes[k*7 +: 7] !== exp_note[ev_count][6:0]) begin
                            $display("** 第 %0d 个事件音高错：期望 %0d，实际 %0d",
                                     ev_count, exp_note[ev_count], mix_notes[k*7 +: 7]);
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
        // 走带比最后一个音多走 1 tick 才发现曲终
        if (tick_pos !== SONG_LEN + 1) begin
            $display("** 曲终 tick 应为 %0d，实际 %0d", SONG_LEN + 1, tick_pos);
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
