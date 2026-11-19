`timescale 1ns/1ps
// Six built-ins plus one committed custom slot (6), sharing ONE polyphonic scheduler.
// Existing top-level interface, button behavior and App playback control retained.
module autoplay_player #(
    parameter integer CLK_HZ=50000000,
    parameter integer BASE_NOTE=60,
    parameter integer DEBOUNCE_CYCLES=CLK_HZ/200,
    parameter integer HOLD_CYCLES=(CLK_HZ/1000)*1500,
    parameter PRESSED_LEVEL=1'b1,
    parameter integer LOOP_ENABLE=0
)(
    input wire clk,rst_n,sample_ce,button_in,panel_enable,
    output wire panel_press,
    input wire [11:0] key_gate,key_on,
    input wire [83:0] key_notes,key_velocities,
    input wire key_event_valid,
    output wire [11:0] mix_gate,mix_on,
    output wire [83:0] mix_notes,mix_velocities,
    output wire mix_event_valid,
    output reg playing,
    output reg [3:0] song_sel,
    output wire [15:0] tick_pos,
    output wire song_end,
    output wire [11:0] seq_gate_debug,seq_on_debug,
    output wire guide_playing,
    output wire [83:0] guide_velocities,
    output wire [5:0] guide_beat_pos,
    output wire [15:0] guide_ticks_to_next,
    output wire [3:0] guide_next_key0,guide_next_key1,
    input wire ext_playback_set,ext_playback_run,
    input wire [3:0] ext_playback_song,
    input wire playback_inhibit,
    input wire download_valid,
    input wire [7:0] download_events,
    input wire [15:0] download_fpt, download_length,
    output wire [7:0] download_addr,
    input wire [35:0] download_word
);
    localparam [3:0] LAST_SONG=4'd5, DOWNLOAD_SONG=4'd6;
    localparam integer HOLD_W=(HOLD_CYCLES>1)?$clog2(HOLD_CYCLES+1):1;
    wire held,press_event,release_event;
    button_event #(.DEBOUNCE_CYCLES(DEBOUNCE_CYCLES),.PRESSED_LEVEL(PRESSED_LEVEL)) u_button(
        .clk(clk),.rst_n(rst_n),.button_in(button_in),
        .held(held),.press_event(press_event),.release_event(release_event)
    );
    assign panel_press=press_event;
    reg [HOLD_W-1:0] hold_count;
    reg long_handled,restart,song_end_d;
    wire playback_blocked=(playback_inhibit===1'b1);
    wire download_ready=(download_valid===1'b1);
    wire selected_download=(song_sel==DOWNLOAD_SONG);
    wire ext_song_valid=(ext_playback_song<=LAST_SONG) ||
                        (ext_playback_song==DOWNLOAD_SONG && download_ready);
    wire [3:0] next_panel_song=(song_sel<LAST_SONG)?song_sel+4'd1:
                              (song_sel==LAST_SONG && download_ready)?DOWNLOAD_SONG:4'd0;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            playing<=0;song_sel<=0;hold_count<=0;long_handled<=0;restart<=0;song_end_d<=0;
        end else begin
            restart<=0;song_end_d<=song_end;
            if(song_end && !song_end_d && LOOP_ENABLE==0) playing<=0;
            if(!panel_enable)begin hold_count<=0;long_handled<=1;end
            else if(!held) begin
                hold_count<=0;
                if(release_event) begin
                    if(!long_handled && !playback_blocked) begin
                        song_sel<=next_panel_song;
                        restart<=1;
                    end
                    long_handled<=0;
                end
            end else if(!long_handled) begin
                if(hold_count==HOLD_CYCLES[HOLD_W-1:0]-1'b1) begin
                    if(!playback_blocked) begin playing<=~playing;restart<=1;end
                    long_handled<=1;
                end else hold_count<=hold_count+1'b1;
            end
            // Invalid built-in IDs never alias an unrelated song.
            if(ext_playback_set===1'b1 &&
               (!ext_playback_run || (!playback_blocked && ext_song_valid))) begin
                if(ext_playback_run) song_sel<=ext_playback_song;
                playing<=ext_playback_run;restart<=1;
            end
            if(playback_blocked && playing) begin playing<=0;restart<=1;end
            // SB/SA/reset invalidates slot 6; never leave an empty slot selected.
            // An explicit same-cycle start of a valid built-in still wins.
            if(selected_download && !download_ready &&
               !(ext_playback_set===1'b1 && ext_playback_run && !playback_blocked && ext_song_valid)) begin
                song_sel<=0;playing<=0;restart<=1;
            end
        end
    end

    wire [11:0] core_gate,core_on,core_off,core_guide,core_guide_on;
    wire [83:0] core_notes,core_vels,core_guide_vels;
    wire [15:0] core_tick,core_to_next;
    wire [5:0] core_beat;
    wire [3:0] core_next0,core_next1;
    wire core_end,core_frame_valid;
    reg seq_ready,exclusive_active_d;
    wire audible_run=playing && !restart && (!selected_download || download_ready);
    // Preserve hand-priority overlay for the four original monophonic scores.
    // Polyphonic scores 4/5 and downloaded slot 6 reserve all input slots.
    wire exclusive_active=playing && song_sel>=4'd4;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin seq_ready<=0;exclusive_active_d<=0;end
        else begin
            exclusive_active_d<=exclusive_active;
            if(!playing || restart) seq_ready<=0;
            else if(core_frame_valid) seq_ready<=1;
        end
    end
    wire live=audible_run && (seq_ready || core_frame_valid);
    wire [11:0] manual_gate=exclusive_active ? 12'd0 : key_gate;
    wire [11:0] manual_on=exclusive_active ? 12'd0 :
        key_on | (exclusive_active_d ? key_gate : 12'd0);
    wire manual_valid=(!exclusive_active && key_event_valid) ||
        (exclusive_active!=exclusive_active_d);

    autoplay_poly_sequencer u_seq(
        .clk(clk),.rst_n(rst_n),.sample_ce(sample_ce),.song_sel(song_sel),
        .run(audible_run),.restart(restart),.loop_en(LOOP_ENABLE!=0),
        .download_valid(download_valid),.download_events(download_events),
        .download_fpt(download_fpt),.download_length(download_length),
        .download_addr(download_addr),.download_word(download_word),
        .seq_gate(core_gate),.seq_on(core_on),.seq_off(core_off),
        .seq_notes(core_notes),.seq_vels(core_vels),
        .guide_mask(core_guide),.guide_on(core_guide_on),.guide_velocities(core_guide_vels),
        .tick_pos(core_tick),.beat_pos(core_beat),.ticks_to_next(core_to_next),
        .next_key0(core_next0),.next_key1(core_next1),.active_count(),
        .song_end(core_end),.frame_valid(core_frame_valid),.busy(),.overrun()
    );
    autoplay_note_merge u_merge(
        .clk(clk),.rst_n(rst_n),.auto_play(live),
        .key_gate(manual_gate),.key_on(manual_on),.key_notes(key_notes),
        .key_velocities(key_velocities),.key_event_valid(manual_valid),
        .seq_gate(live?core_gate:12'd0),.seq_on(live?core_on:12'd0),
        .seq_notes(core_notes),.seq_vels(core_vels),
        .mix_gate(mix_gate),.mix_on(mix_on),.mix_notes(mix_notes),
        .mix_velocities(mix_velocities),.mix_event_valid(mix_event_valid)
    );
    assign tick_pos=live?core_tick:16'd0;
    assign song_end=seq_ready && !restart && core_end;
    assign guide_playing=audible_run;
    assign guide_velocities=live?core_guide_vels:84'd0;
    assign guide_beat_pos=live?core_beat:6'd0;
    assign guide_ticks_to_next=live?core_to_next:16'd0;
    assign guide_next_key0=live?core_next0:4'hf;
    assign guide_next_key1=live?core_next1:4'hf;
    assign seq_gate_debug=live?core_guide:12'd0;
    assign seq_on_debug=live?core_guide_on:12'd0;
`ifndef SYNTHESIS
    initial begin
        if(HOLD_CYCLES<1 || DEBOUNCE_CYCLES<1)
            $fatal(1,"Button timing parameters must be positive");
    end
`endif
endmodule

