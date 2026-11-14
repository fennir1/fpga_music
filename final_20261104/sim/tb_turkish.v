`timescale 1ns/1ps
// 验证土耳其进行曲（song 5）接入 autoplay_player 后能正确走完 120 个事件。
// 基准：fpga_music/songs/poly/turkish_march.json
//   tick 0   -> midi 71 vel 90 slot 0
//   tick 24  -> midi 69 vel 90 slot 0
//   tick 48  -> midi 68 vel 90 slot 0
//   tick 72  -> midi 69 vel 90 slot 0
//   tick 96  -> midi 57 slot 0 + midi 72 slot 1
//   共 120 事件，1920 tick，120 BPM -> frames_per_tick = 500
module tb_turkish;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg sample_ce = 1'b0;
    reg button_in = 1'b0;
    reg [11:0] key_gate = 12'd0, key_on = 12'd0;
    reg [83:0] key_notes = 84'd0, key_velocities = 84'd0;
    reg key_event_valid = 1'b0;

    wire [11:0] mix_gate, mix_on;
    wire [83:0] mix_notes, mix_velocities;
    wire mix_event_valid;
    wire playing, song_end, guide_playing;
    wire [3:0] song_sel;
    wire [15:0] tick_pos;
    wire [11:0] seq_gate_debug, seq_on_debug;
    wire [83:0] guide_velocities;
    wire [5:0] guide_beat_pos;
    wire [15:0] guide_ticks_to_next;
    wire [3:0] guide_next_key0, guide_next_key1;

    reg ext_playback_set = 1'b0;
    reg ext_playback_run = 1'b0;
    reg [3:0] ext_playback_song = 4'd0;

    autoplay_player #(
        .CLK_HZ(1000),
        .BASE_NOTE(60),
        .LOOP_ENABLE(0)
    ) dut (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .button_in(button_in),
        .key_gate(key_gate), .key_on(key_on),
        .key_notes(key_notes), .key_velocities(key_velocities),
        .key_event_valid(key_event_valid),
        .mix_gate(mix_gate), .mix_on(mix_on),
        .mix_notes(mix_notes), .mix_velocities(mix_velocities),
        .mix_event_valid(mix_event_valid),
        .playing(playing), .song_sel(song_sel),
        .tick_pos(tick_pos), .song_end(song_end),
        .seq_gate_debug(seq_gate_debug), .seq_on_debug(seq_on_debug),
        .guide_playing(guide_playing),
        .guide_velocities(guide_velocities),
        .guide_beat_pos(guide_beat_pos),
        .guide_ticks_to_next(guide_ticks_to_next),
        .guide_next_key0(guide_next_key0), .guide_next_key1(guide_next_key1),
        .ext_playback_set(ext_playback_set),
        .ext_playback_run(ext_playback_run),
        .ext_playback_song(ext_playback_song),
        .playback_inhibit(1'b0)
    );

    always #5 clk = ~clk;

    // sample_ce：每 4 个时钟一个脉冲，代替 48 kHz
    reg [1:0] sce = 2'd0;
    always @(posedge clk) begin
        sce <= sce + 1'b1;
        sample_ce <= (sce == 2'd1);
    end

    integer errors = 0;
    integer onsets = 0;
    integer i;
    reg [15:0] max_tick = 16'd0;

    always @(posedge clk) if (tick_pos > max_tick) max_tick <= tick_pos;

    // 打印每次起音（mix_on 中力度非零的槽）
    always @(posedge clk) begin
        if (mix_event_valid && (mix_on != 12'd0)) begin
            $write("ONSET tick=%0d beat=%0d :", tick_pos, guide_beat_pos);
            for (i = 0; i < 12; i = i + 1) begin
                if (mix_on[i] && (mix_velocities[i*7 +: 7] != 7'd0)) begin
                    $write(" slot%0d/midi%0d/vel%0d", i, mix_notes[i*7 +: 7], mix_velocities[i*7 +: 7]);
                    onsets = onsets + 1;
                end
            end
            $write("\n");
        end
    end

    // 检查前 5 个 tick 的起音是否与 JSON 一致
    reg [15:0] first_ticks [0:4];
    reg [6:0]  first_notes [0:4];
    integer    seen = 0;
    initial begin
        first_ticks[0] = 16'd0;  first_notes[0] = 7'd71;
        first_ticks[1] = 16'd24; first_notes[1] = 7'd69;
        first_ticks[2] = 16'd48; first_notes[2] = 7'd68;
        first_ticks[3] = 16'd72; first_notes[3] = 7'd69;
        first_ticks[4] = 16'd96; first_notes[4] = 7'd57;
    end

    always @(posedge clk) begin
        if (mix_event_valid && (mix_on != 12'd0) && (seen < 5)) begin
            // 该 tick 的第一个非零槽音高
            begin : find_first
                integer k;
                reg found;
                found = 1'b0;
                for (k = 0; k < 12; k = k + 1) begin
                    if (!found && mix_on[k] && (mix_velocities[k*7 +: 7] != 7'd0)) begin
                        found = 1'b1;
                        if (tick_pos !== first_ticks[seen]) begin
                            $display("FAIL onset %0d: tick=%0d expected %0d", seen, tick_pos, first_ticks[seen]);
                            errors = errors + 1;
                        end
                        if (mix_notes[k*7 +: 7] !== first_notes[seen]) begin
                            $display("FAIL onset %0d: midi=%0d expected %0d", seen, mix_notes[k*7 +: 7], first_notes[seen]);
                            errors = errors + 1;
                        end
                    end
                end
            end
            seen = seen + 1;
        end
    end

    initial begin
        rst_n = 1'b0;
        repeat (20) @(posedge clk);
        rst_n = 1'b1;
        repeat (20) @(posedge clk);

        // 选第 5 首并开播（等价于 App 发 S,5 + 播放）
        @(posedge clk);
        ext_playback_song <= 4'd5;
        ext_playback_run  <= 1'b1;
        ext_playback_set  <= 1'b1;
        @(posedge clk);
        ext_playback_set  <= 1'b0;

        // 1920 tick * 500 sample * 4 clk = 3,840,000 clk，留 10% 余量
        repeat (4200000) @(posedge clk);

        $display("----------------------------------------");
        $display("song_sel      = %0d (expect 5)", song_sel);
        $display("onsets seen   = %0d", onsets);
        $display("first-5 check = %0d", (seen >= 5) ? 5 : seen);
        $display("tick_pos      = %0d (归零，曲子已结束)", tick_pos);
        $display("max_tick      = %0d (expect ~1920)", max_tick);
        $display("song_end      = %0d", song_end);
        $display("playing       = %0d (expect 0, LOOP_ENABLE=0)", playing);
        $display("errors        = %0d", errors);
        if (song_sel !== 4'd5) errors = errors + 1;
        if (seen < 5) errors = errors + 1;
        if (onsets != 120) errors = errors + 1;
        if (max_tick < 16'd1900) errors = errors + 1;
        if (playing !== 1'b0) errors = errors + 1;
        if (errors == 0) $display("PASS");
        else             $display("FAIL errors=%0d", errors);
        $finish;
    end
endmodule
