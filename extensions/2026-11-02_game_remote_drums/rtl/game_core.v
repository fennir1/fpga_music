// 功能：板上跟弹练习与节奏挑战，只判断实体按键。
`timescale 1ns/1ps
// Board-local game judge. Uses ONLY physical key_on, never merged auto/remote.
// mode=0 wait-for-correct, mode=1 rhythm window (+/- WINDOW_TICKS).
// Duration is displayed, NOT judged. One new key per target; chords are wrong.
// key_notes must be the EFFECTIVE sounding MIDI values (including octave).
// Keep key mapping fixed while running. Outputs never trigger the sound engine.
module game_core #(
    parameter integer WINDOW_TICKS=6
)(
    input wire clk, rst_n, sample_ce,
    input wire start, stop, mode,
    input wire [7:0] song_count,
    input wire [15:0] song_fpt, target_start,
    input wire [7:0] target_duration,
    input wire [6:0] target_pitch, preview_pitch,
    input wire preview_valid,
    input wire [11:0] key_on,
    input wire [83:0] key_notes,
    output reg [7:0] index,
    output reg running, finished,
    output reg [15:0] tick, hits, wrong, missed,
    output reg hit_pulse, wrong_pulse, miss_pulse,
    output reg [2:0] fault, // 0 none;1 no song;2 target unmapped;3 too-short rhythm spacing
    output reg [11:0] target_mask,
    output reg [3:0] preview_key,
    output wire [15:0] ticks_to_target,
    output reg [5:0] beat_pos
);
    reg active_mode;
    reg [15:0] sample_count, fpt;
    reg [7:0] count_latched;
    reg previous_start;
    reg [16:0] previous_target;
    reg have_previous;
    reg [11:0] matching;
    integer k;
    always @* begin
        target_mask=0; matching=0; preview_key=15;
        for(k=11;k>=0;k=k-1) begin
            if(key_notes[k*7 +:7]==target_pitch) begin
                target_mask=12'b1<<k; // lowest matching physical key for guide
                matching[k]=key_on[k];
            end
            if(preview_valid && key_notes[k*7 +:7]==preview_pitch) preview_key=k;
        end
    end
    wire [16:0] now_tick={1'b0,tick};
    wire [16:0] due={1'b0,target_start};
    wire in_window=(now_tick+WINDOW_TICKS>=due) && (now_tick<=due+WINDOW_TICKS);
    wire one_press=(key_on!=0) && ((key_on & (key_on-12'd1))==0);
    wire correct=one_press && (matching!=0) &&
                 (active_mode ? in_window : tick>=target_start);
    wire expired=active_mode && now_tick>due+WINDOW_TICKS;
    assign ticks_to_target=(running && tick<target_start) ? target_start-tick : 16'd0;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            index<=0; running<=0; finished<=0; tick<=0; hits<=0; wrong<=0; missed<=0;
            hit_pulse<=0; wrong_pulse<=0; miss_pulse<=0; fault<=0;
            active_mode<=0; sample_count<=0; fpt<=500; count_latched<=0;
            previous_start<=0; previous_target<=0; have_previous<=0; beat_pos<=0;
        end else begin
            hit_pulse<=0; wrong_pulse<=0; miss_pulse<=0;
            previous_start<=start;
            if(stop) begin running<=0; finished<=0; end
            else if(start && !previous_start && !running) begin
                index<=0; tick<=0; sample_count<=0; hits<=0; wrong<=0; missed<=0;
                finished<=0; beat_pos<=0; active_mode<=mode; have_previous<=0;
                count_latched<=song_count; fpt<=song_fpt;
                fault<=(song_count==0 || song_fpt==0) ? 1 : 0;
                running<=(song_count!=0 && song_fpt!=0);
            end else if(running) begin
                if(target_mask==0) begin fault<=2; running<=0; end
                // Avoid hitting two successive targets in overlapping judgement windows.
                else if(active_mode && have_previous && due<=previous_target+2*WINDOW_TICKS) begin
                    fault<=3; running<=0;
                end else begin
                    if(sample_ce && (active_mode || tick<target_start)) begin
                        if(sample_count==fpt-1'b1) begin
                            sample_count<=0;
                            if(tick!=16'hffff) tick<=tick+1'b1;
                            if(beat_pos==47) beat_pos<=0; else beat_pos<=beat_pos+1'b1;
                        end else sample_count<=sample_count+1'b1;
                    end
                    if(correct || expired) begin
                        previous_target<=due; have_previous<=1;
                        if(correct) begin hits<=hits+1'b1; hit_pulse<=1; end
                        else begin missed<=missed+1'b1; miss_pulse<=1; end
                        if(index+9'd1>={1'b0,count_latched}) begin
                            running<=0; finished<=1;
                        end else index<=index+1'b1;
                    end
                    if(key_on!=0 && !correct) begin
                        if(wrong!=16'hffff) wrong<=wrong+1'b1;
                        wrong_pulse<=1;
                    end
                end
            end
        end
    end
endmodule

