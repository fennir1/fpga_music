`timescale 1ns/1ps
// One physical button: short press selects next song; long press toggles play/stop.
// Extra guide outputs are read-only taps of the EXISTING sequencer.
// Manual input is the post-pressure-capture, post-octave bus from the existing top.
// Output connects to the existing allocator's FIVE event inputs.
module autoplay_player #(
    parameter integer CLK_HZ = 50000000,
    parameter integer BASE_NOTE = 60,
    parameter integer DEBOUNCE_CYCLES = CLK_HZ/200,
    parameter integer HOLD_CYCLES = (CLK_HZ/1000)*1500,
    parameter PRESSED_LEVEL = 1'b1,
    parameter integer LOOP_ENABLE = 0
) (
    input wire clk, rst_n, sample_ce,
    input wire button_in,
    input wire [11:0] key_gate, key_on,
    input wire [83:0] key_notes, key_velocities,
    input wire key_event_valid,
    output wire [11:0] mix_gate, mix_on,
    output wire [83:0] mix_notes, mix_velocities,
    output wire mix_event_valid,
    output reg playing,
    output reg [3:0] song_sel,
    output wire [15:0] tick_pos,
    output wire song_end,
    output wire [11:0] seq_gate_debug, seq_on_debug,
    output wire guide_playing,
    output wire [83:0] guide_velocities,
    output wire [5:0] guide_beat_pos,
    output wire [15:0] guide_ticks_to_next,
    output wire [3:0] guide_next_key0, guide_next_key1,
    input wire ext_playback_set, ext_playback_run,
    input wire [3:0] ext_playback_song,
    input wire playback_inhibit,

    // ---- 下载槽（song 8）：写口 + 头部 ----
    input wire        dl_wr_en,
    input wire [7:0]  dl_wr_addr,
    input wire [35:0] dl_wr_data,
    input wire        dl_valid,
    input wire [7:0]  dl_events,
    input wire [15:0] dl_fpt
);
    wire held, press_event, release_event;
    button_event #(
        .DEBOUNCE_CYCLES(DEBOUNCE_CYCLES),
        .PRESSED_LEVEL(PRESSED_LEVEL)
    ) u_button (
        .clk(clk), .rst_n(rst_n), .button_in(button_in),
        .held(held), .press_event(press_event), .release_event(release_event)
    );

    localparam integer HOLD_W = $clog2(HOLD_CYCLES+1);
    reg [HOLD_W-1:0] hold_count;
    reg long_handled;
    reg restart;
    reg song_end_d;
    localparam [3:0] EXODUS_SONG = 4'd4;
    localparam [3:0] TURKISH_SONG = 4'd5;
    localparam [3:0] DOWNLOAD_SONG = 4'd8;
    wire playback_blocked = playback_inhibit === 1'b1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            playing <= 1'b0;
            song_sel <= 4'd0;
            hold_count <= 0;
            long_handled <= 1'b0;
            restart <= 1'b0;
            song_end_d <= 1'b0;
        end else begin
            restart <= 1'b0;
            song_end_d <= song_end;
            if (song_end && !song_end_d && !LOOP_ENABLE)
                playing <= 1'b0;

            if (!held) begin
                hold_count <= 0;
                // held falls one clock before release_event is consumed.
                // Retain long_handled until release_event to suppress a false short press.
                if (release_event) begin
                    if (!long_handled && !playback_blocked) begin
                        song_sel <= (song_sel==TURKISH_SONG) ? 4'd0 : song_sel+1'b1;
                        restart <= 1'b1; // A playing song restarts; a stopped one stays stopped.
                    end
                    long_handled <= 1'b0;
                end
            end else if (!long_handled) begin
                if (hold_count == HOLD_CYCLES-1) begin
                    if (!playback_blocked) begin
                        playing <= ~playing;
                        restart <= 1'b1;
                    end
                    long_handled <= 1'b1;
                end else hold_count <= hold_count+1'b1;
            end

            // App and button share one player. A coincident App command wins.
            if (ext_playback_set === 1'b1 && (!ext_playback_run || !playback_blocked)) begin
                song_sel <= ext_playback_run ? ext_playback_song : song_sel;
                playing <= ext_playback_run;
                restart <= 1'b1;
            end
            if (playback_blocked && playing) begin
                playing <= 1'b0;
                restart <= 1'b1;
            end
        end
    end

    wire audible_run = playing && !restart;
    wire exodus_selected = song_sel == EXODUS_SONG;
    wire turkish_selected = song_sel == TURKISH_SONG;
    // Both poly songs drive the same 12 allocator slots through the same mux.
    wire poly_selected = exodus_selected || turkish_selected;
    wire exodus_active = playing && exodus_selected;
    wire turkish_active = playing && turkish_selected;
    wire [11:0] legacy_gate, legacy_on, exodus_gate, exodus_on, turkish_gate, turkish_on;
    wire [83:0] legacy_notes, legacy_vels, exodus_notes, exodus_vels, turkish_notes, turkish_vels;
    wire [15:0] legacy_tick, exodus_tick, legacy_to_next, exodus_to_next, turkish_tick, turkish_to_next;
    wire [5:0] legacy_beat, exodus_beat, turkish_beat;
    wire [3:0] legacy_next0, legacy_next1, exodus_next0, exodus_next1, turkish_next0, turkish_next1;
    wire legacy_end, exodus_end, turkish_end;
    wire [11:0] exodus_guide, exodus_guide_on;
    wire [83:0] exodus_guide_vels;
    wire [11:0] turkish_guide;
    // 下载槽（song 8）：和内置曲并列的第四个音源
    wire        dl_selected = (song_sel == DOWNLOAD_SONG);
    wire        dl_active   = playing && dl_selected;
    wire        dl_live     = dl_active && !restart;
    wire [11:0] dl_gate, dl_on, dl_off;
    wire [83:0] dl_notes, dl_vels;
    wire [15:0] dl_tick, dl_to_next;
    wire [5:0]  dl_beat;
    wire [3:0]  dl_next0, dl_next1;
    wire        dl_end;
    wire [11:0] dl_guide;
    reg exodus_active_d, exodus_ready;
    reg turkish_active_d, turkish_ready;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            exodus_active_d <= 1'b0;
            exodus_ready <= 1'b0;
            turkish_active_d <= 1'b0;
            turkish_ready <= 1'b0;
        end else begin
            exodus_active_d <= exodus_active;
            if (!exodus_active || restart)
                exodus_ready <= 1'b0;
            else if (|exodus_on)
                exodus_ready <= 1'b1;
            turkish_active_d <= turkish_active;
            if (!turkish_active || restart)
                turkish_ready <= 1'b0;
            else if (|turkish_on)
                turkish_ready <= 1'b1;
        end
    end

    // Publish the first tick's chord as soon as the fresh restart commits it.
    wire exodus_live = exodus_active && !restart && (exodus_ready || (|exodus_on));
    wire turkish_live = turkish_active && !restart && (turkish_ready || (|turkish_on));
    wire [11:0] seq_gate = dl_selected ? (dl_live ? dl_gate : 12'd0) :
                           exodus_selected ? (exodus_live ? exodus_gate : 12'd0) :
                           turkish_selected ? (turkish_live ? turkish_gate : 12'd0) :
                           legacy_gate;
    wire [11:0] seq_on = dl_selected ? (dl_live ? dl_on : 12'd0) :
                         exodus_selected ? (exodus_live ? exodus_on : 12'd0) :
                         turkish_selected ? (turkish_live ? turkish_on : 12'd0) :
                         legacy_on;
    wire [83:0] seq_notes = dl_selected ? dl_notes :
                            exodus_selected ? exodus_notes :
                            turkish_selected ? turkish_notes : legacy_notes;
    wire [83:0] seq_vels = dl_selected ? dl_vels :
                           exodus_selected ? exodus_vels :
                           turkish_selected ? turkish_vels : legacy_vels;

    // The polyphonic slots are independent of pitch class. Reserve all
    // allocator inputs during a poly song, then retrigger any still-held manual keys.
    wire poly_active = exodus_active || turkish_active;
    wire poly_active_d = exodus_active_d || turkish_active_d;
    wire [11:0] manual_gate = poly_active ? 12'd0 : key_gate;
    wire [11:0] manual_on = poly_active ? 12'd0 :
                            key_on | (poly_active_d ? key_gate : 12'd0);
    wire manual_valid = (!poly_active && key_event_valid) ||
                        (poly_active != poly_active_d);

    autoplay_sequencer #(.BASE_NOTE(BASE_NOTE)) u_seq (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .song_sel(song_sel), .run(audible_run && !poly_selected), .restart(restart),
        .loop_en(LOOP_ENABLE != 0),
        .seq_gate(legacy_gate), .seq_on(legacy_on), .seq_off(),
        .seq_notes(legacy_notes), .seq_vels(legacy_vels),
        .tick_pos(legacy_tick), .beat_pos(legacy_beat), .ticks_to_next(legacy_to_next),
        .next_key0(legacy_next0), .next_key1(legacy_next1), .next_note0(), .next_note1(),
        .next_octave0(), .next_octave1(), .cur_note(), .cur_octave(),
        .note_active(), .song_end(legacy_end)
    );

    autoplay_exodus_sequencer u_exodus (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .run(audible_run && exodus_selected), .restart(restart && exodus_active),
        .loop_en(LOOP_ENABLE != 0),
        .seq_gate(exodus_gate), .seq_on(exodus_on),
        .seq_notes(exodus_notes), .seq_vels(exodus_vels),
        .guide_mask(exodus_guide), .guide_on(exodus_guide_on), .guide_vels(exodus_guide_vels),
        .tick_pos(exodus_tick), .beat_pos(exodus_beat), .ticks_to_next(exodus_to_next),
        .next_key0(exodus_next0), .next_key1(exodus_next1), .song_end(exodus_end)
    );

    // Turkish March reuses the poly sequencer from the sibling project verbatim.
    // poly_song_rom holds turkish_march at index 0 (120 events, 120 BPM).
    poly_sequencer #(.KEY_SLOTS(12), .SONG_SLOTS(2)) u_turkish (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .song_sel(2'd0), .run(audible_run && turkish_selected),
        .restart(restart && turkish_active), .loop_en(LOOP_ENABLE != 0),
        .seq_gate(turkish_gate), .seq_on(turkish_on), .seq_off(),
        .seq_notes(turkish_notes), .seq_vels(turkish_vels),
        .guide_mask(turkish_guide),
        .tick_pos(turkish_tick), .beat_pos(turkish_beat), .ticks_to_next(turkish_to_next),
        .next_key0(turkish_next0), .next_key1(turkish_next1),
        .active_count(), .song_end(turkish_end)
    );

    // 下载槽播放器：读 bt_song_writer 写进来的 RAM。
    // 手弹仍然合并进来（和内置曲一致），不占用 poly_active 的独占逻辑。
    bt_dl_player u_download (
        .clk(clk), .rst_n(rst_n), .sample_ce(sample_ce),
        .run(audible_run && dl_selected),
        .restart(restart && dl_active),
        .loop_en(LOOP_ENABLE != 0),
        .wr_en(dl_wr_en), .wr_addr(dl_wr_addr), .wr_data(dl_wr_data),
        .dl_valid(dl_valid), .dl_events(dl_events), .dl_fpt(dl_fpt),
        .seq_gate(dl_gate), .seq_on(dl_on), .seq_off(dl_off),
        .seq_notes(dl_notes), .seq_vels(dl_vels),
        .guide_mask(dl_guide),
        .tick_pos(dl_tick), .beat_pos(dl_beat), .ticks_to_next(dl_to_next),
        .next_key0(dl_next0), .next_key1(dl_next1),
        .active_count(), .song_end(dl_end)
    );

    autoplay_note_merge u_merge (
        .clk(clk), .rst_n(rst_n), .auto_play(audible_run),
        .key_gate(manual_gate), .key_on(manual_on),
        .key_notes(key_notes), .key_velocities(key_velocities),
        .key_event_valid(manual_valid),
        .seq_gate(seq_gate), .seq_on(seq_on),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .mix_gate(mix_gate), .mix_on(mix_on),
        .mix_notes(mix_notes), .mix_velocities(mix_velocities),
        .mix_event_valid(mix_event_valid)
    );
    assign tick_pos = dl_selected ? (dl_live ? dl_tick : 16'd0) :
                      exodus_selected ? (exodus_live ? exodus_tick : 16'd0) :
                      turkish_selected ? (turkish_live ? turkish_tick : 16'd0) :
                      legacy_tick;
    assign song_end = dl_selected ? (dl_live && dl_end) :
                      exodus_selected ? (exodus_ready && !restart && exodus_end) :
                      turkish_selected ? (turkish_ready && !restart && turkish_end) :
                      legacy_end;
    assign guide_playing = audible_run;
    // guide_velocities is pitch-class indexed for the legacy and Exodus paths.
    // poly_sequencer only exposes slot-indexed velocities, so Turkish gets 0 here
    // rather than a silently wrong mapping. (This port is unconnected in top.v.)
    assign guide_velocities = dl_selected ? dl_vels :
                              exodus_selected ? (exodus_live ? exodus_guide_vels : 84'd0) :
                              turkish_selected ? 84'd0 :
                              legacy_vels;
    assign guide_beat_pos = dl_selected ? (dl_live ? dl_beat : 6'd0) :
                            exodus_selected ? (exodus_live ? exodus_beat : 6'd0) :
                            turkish_selected ? (turkish_live ? turkish_beat : 6'd0) :
                            legacy_beat;
    assign guide_ticks_to_next = dl_selected ? (dl_live ? dl_to_next : 16'd0) :
                                 exodus_selected ? (exodus_live ? exodus_to_next : 16'd0) :
                                 turkish_selected ? (turkish_live ? turkish_to_next : 16'd0) :
                                 legacy_to_next;
    assign guide_next_key0 = dl_selected ? (dl_live ? dl_next0 : 4'hf) :
                             exodus_selected ? (exodus_live ? exodus_next0 : 4'hf) :
                             turkish_selected ? (turkish_live ? turkish_next0 : 4'hf) :
                             legacy_next0;
    assign guide_next_key1 = dl_selected ? (dl_live ? dl_next1 : 4'hf) :
                             exodus_selected ? (exodus_live ? exodus_next1 : 4'hf) :
                             turkish_selected ? (turkish_live ? turkish_next1 : 4'hf) :
                             legacy_next1;
    assign seq_gate_debug = dl_selected ? (dl_live ? dl_guide : 12'd0) :
                            exodus_selected ? (exodus_live ? exodus_guide : 12'd0) :
                            turkish_selected ? (turkish_live ? turkish_guide : 12'd0) :
                            legacy_gate;
    assign seq_on_debug = dl_selected ? (dl_live ? dl_gate : 12'd0) :
                          exodus_selected ? (exodus_live ? exodus_guide_on : 12'd0) :
                          turkish_selected ? (turkish_live ? turkish_gate : 12'd0) :
                          legacy_on;

`ifndef SYNTHESIS
    initial begin
        if (HOLD_CYCLES<1 || DEBOUNCE_CYCLES<1)
            $fatal(1,"Button timing parameters must be positive");
    end
`endif
endmodule
