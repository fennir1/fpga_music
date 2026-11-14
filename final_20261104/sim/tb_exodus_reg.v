`timescale 1ns/1ps
// 出埃及记（song 4）回归：验证把 poly 逻辑并进来之后，Exodus 路径行为不变。
// 只打印起音序列，由外部 diff 新旧 autoplay_player.v 的输出。
module tb_exodus_reg;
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
        .CLK_HZ(1000), .BASE_NOTE(60), .LOOP_ENABLE(0)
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

    reg [1:0] sce = 2'd0;
    always @(posedge clk) begin
        sce <= sce + 1'b1;
        sample_ce <= (sce == 2'd1);
    end

    integer onsets = 0;
    integer i;
    reg [3:0] test_song = 4'd4;
    always @(posedge clk) begin
        if (mix_event_valid && (mix_on != 12'd0)) begin
            $write("ONSET tick=%0d :", tick_pos);
            for (i = 0; i < 12; i = i + 1) begin
                if (mix_on[i] && (mix_velocities[i*7 +: 7] != 7'd0)) begin
                    $write(" slot%0d/midi%0d/vel%0d", i, mix_notes[i*7 +: 7], mix_velocities[i*7 +: 7]);
                    onsets = onsets + 1;
                end
            end
            $write("\n");
        end
    end

    initial begin
        if (!$value$plusargs("SONG=%d", test_song)) test_song = 4'd4;
        rst_n = 1'b0;
        repeat (20) @(posedge clk);
        rst_n = 1'b1;
        repeat (20) @(posedge clk);

        @(posedge clk);
        ext_playback_song <= test_song;
        ext_playback_run  <= 1'b1;
        ext_playback_set  <= 1'b1;
        @(posedge clk);
        ext_playback_set  <= 1'b0;

        // 2304 tick * 625 sample * 4 clk = 5,760,000 clk
        repeat (6200000) @(posedge clk);

        $display("SUMMARY song_sel=%0d onsets=%0d playing=%0d", song_sel, onsets, playing);
        $finish;
    end
endmodule
