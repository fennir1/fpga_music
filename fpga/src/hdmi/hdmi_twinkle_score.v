`timescale 1ns/1ps
// HDMI guide for the existing autoplay ROM's song 1 (Twinkle, 120 BPM).
// Source is sys_clk. hdmi_view owns the clock crossing and frame commit.
module hdmi_twinkle_score (
    input  wire clk, rst_n,
    input  wire autoplay_playing,
    input  wire [3:0] autoplay_song,
    input  wire [15:0] autoplay_tick,
    input  wire [5:0] autoplay_beat,
    input  wire [11:0] autoplay_keys,
    input  wire signed [7:0] octave_offset,
    input  wire state_ready,
    output wire state_valid,
    output wire [687:0] state_data
);
    localparam [11:0] PAGE_0 = 12'd48, PAGE_1 = 12'd816, PAGE_2 = 12'd1584;
    localparam [15:0] SONG_END = 16'd2352;
    localparam [3:0] TWINKLE_ID = 4'd1;

    // The first note follows the existing player's 48-tick count-in.
    wire follow = autoplay_playing && autoplay_song == TWINKLE_ID;
    wire target = follow && autoplay_tick >= {4'd0,PAGE_0} && autoplay_tick < SONG_END;
    wire [7:0] octave_number = 8'd4 + octave_offset;

    reg [39:0] meta_tick, meta_page, meta_row, sent_meta;
    reg [1:0] page, row_page, sent_page;
    reg [9:0] page_tick;
    reg [8:0] row_tick;
    reg second_row;
    reg [3:0] sent_cursor;

    wire [11:0] captured_tick = meta_tick[11:0];
    wire [9:0] second_row_tick = page_tick - 10'd384;

    function [2:0] row_note_index;
        input [8:0] offset;
        begin
            if (offset >= 9'd288) row_note_index = 3'd6;
            else if (offset >= 9'd240) row_note_index = 3'd5;
            else if (offset >= 9'd192) row_note_index = 3'd4;
            else if (offset >= 9'd144) row_note_index = 3'd3;
            else if (offset >= 9'd96) row_note_index = 3'd2;
            else if (offset >= 9'd48) row_note_index = 3'd1;
            else row_note_index = 3'd0;
        end
    endfunction

    // Only the small page/cursor/transport snapshot is registered. Constant
    // event data stays stable with sent_page until the next accepted transfer.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            meta_tick <= 0;
            meta_page <= 0;
            meta_row <= 0;
            sent_meta <= {6'd0,4'd4,12'd0,18'd0};
            page <= 0;
            page_tick <= 0;
            row_page <= 0;
            row_tick <= 0;
            second_row <= 1'b0;
            sent_page <= 0;
            sent_cursor <= 0;
        end else begin
            meta_tick <= {follow ? autoplay_beat : 6'd0, octave_number[3:0],
                          target ? autoplay_keys : 12'd0, target, follow,
                          follow ? autoplay_tick : 16'd0};

            meta_page <= meta_tick;
            if (!meta_tick[17] || captured_tick < PAGE_1) begin
                page <= 2'd0;
                page_tick <= meta_tick[17] ? captured_tick[9:0] - PAGE_0[9:0] : 10'd0;
            end else if (captured_tick < PAGE_2) begin
                page <= 2'd1;
                page_tick <= captured_tick[9:0] - PAGE_1[9:0];
            end else begin
                page <= 2'd2;
                page_tick <= captured_tick[9:0] - PAGE_2[9:0];
            end

            meta_row <= meta_page;
            row_page <= page;
            second_row <= page_tick >= 10'd384;
            row_tick <= page_tick >= 10'd384 ? second_row_tick[8:0] : page_tick[8:0];

            if (state_ready) begin
                sent_meta <= meta_row;
                sent_page <= row_page;
                sent_cursor <= {1'b0,row_note_index(row_tick)} + (second_row ? 4'd7 : 4'd0);
            end
        end
    end

    // Always offer a snapshot, including the score at idle or after HDMI relock.
    assign state_valid = rst_n;

    // Three pages of fourteen events, copied from autoplay_song_rom.v.
    localparam [503:0] EVENTS_0 = {
        36'h02D060799, 36'h02A0307D9, 36'h0270307D9, 36'h024030819,
        36'h021030819, 36'h01E030839, 36'h01B030839, 36'h015060879,
        36'h0120308B9, 36'h00F0308B9, 36'h00C030879, 36'h009030879,
        36'h006030799, 36'h003030799
    };
    localparam [503:0] EVENTS_1 = {
        36'h05D0607D9, 36'h05A030819, 36'h057030819, 36'h054030839,
        36'h051030839, 36'h04E030879, 36'h04B030879, 36'h0450607D9,
        36'h042030819, 36'h03F030819, 36'h03C030839, 36'h039030839,
        36'h036030879, 36'h033030879
    };
    localparam [503:0] EVENTS_2 = {
        36'h08D060799, 36'h08A0307D9, 36'h0870307D9, 36'h084030819,
        36'h081030819, 36'h07E030839, 36'h07B030839, 36'h075060879,
        36'h0720308B9, 36'h06F0308B9, 36'h06C030879, 36'h069030879,
        36'h066030799, 36'h063030799
    };

    wire [503:0] events = sent_page == 2'd2 ? EVENTS_2 :
                          sent_page == 2'd1 ? EVENTS_1 : EVENTS_0;
    wire [11:0] page_start = sent_page == 2'd2 ? PAGE_2 :
                             sent_page == 2'd1 ? PAGE_1 : PAGE_0;
    hdmi_guide_pack packer (
        .events({72'd0,events}), .event_valid(16'h3fff),
        .cursor(sent_cursor), .target_keys(sent_meta[29:18]),
        .octave(sent_meta[33:30]), .target_octave(4'd4), .target_dynamic(3'd3),
        .transport_tick(sent_meta[15:0]), .beat_tick(sent_meta[39:34]),
        .song_id(TWINKLE_ID), .bpm(16'd120),
        .playing(sent_meta[16]), .target_valid(sent_meta[17]),
        .page_start_tick({4'd0,page_start}), .packed_state(state_data)
    );
endmodule
