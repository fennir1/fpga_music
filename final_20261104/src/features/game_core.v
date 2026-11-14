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
    input wire preview_valid, event_ready,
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
    reg [15:0] target_start_q;
    reg [6:0] target_pitch_q;
    reg [7:0] target_index_q;
    reg [11:0] pending_press;
    reg target_valid_q;
    wire target_ready=target_valid_q && (target_index_q==index);
    wire [11:0] press=key_on|pending_press;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin target_start_q<=0;target_pitch_q<=60;target_index_q<=0;target_valid_q<=0;pending_press<=0;end
        else begin
            target_valid_q<=event_ready;
            if(event_ready) begin
                target_start_q<=target_start;
                target_pitch_q<=target_pitch;
                target_index_q<=index;
            end
            if(!running || start || stop || target_ready) pending_press<=0;
            else pending_press<=pending_press|key_on;
        end
    end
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
            if(key_notes[k*7 +:7]==target_pitch_q) begin
                target_mask=12'b1<<k; // lowest matching physical key for guide
                matching[k]=press[k];
            end
            if(preview_valid && key_notes[k*7 +:7]==preview_pitch) preview_key=k;
        end
    end
    wire [16:0] now_tick={1'b0,tick};
    wire [16:0] due={1'b0,target_start_q};
    wire in_window=(now_tick+WINDOW_TICKS>=due) && (now_tick<=due+WINDOW_TICKS);
    wire one_press=(press!=0) && ((press & (press-12'd1))==0);
    wire correct=one_press && (matching!=0) &&
                 (active_mode ? in_window : tick>=target_start_q);
    wire expired=active_mode && now_tick>due+WINDOW_TICKS;
    wire start_game=start && !previous_start && !running;
    wire spacing_fault=active_mode && have_previous && due<=previous_target+2*WINDOW_TICKS;
    wire has_next=({1'b0,index}+9'd1 < {1'b0,count_latched});
    assign ticks_to_target=(running && event_ready && tick<target_start) ? target_start-tick : 16'd0;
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
            else if(start_game) begin
                index<=0; tick<=0; sample_count<=0; hits<=0; wrong<=0; missed<=0;
                finished<=0; beat_pos<=0; active_mode<=mode; have_previous<=0;
                count_latched<=song_count; fpt<=song_fpt;
                fault<=(song_count==0 || song_fpt==0) ? 1 : 0;
                running<=(song_count!=0 && song_fpt!=0);
            end else if(running) begin
                if(target_ready && target_mask==0) begin fault<=2; running<=0; end
                // Avoid hitting two successive targets in overlapping judgement windows.
                else if(target_ready && spacing_fault) begin
                    fault<=3; running<=0;
                end else begin
                    if(sample_ce && (active_mode || !target_ready || tick<target_start_q)) begin
                        if(sample_count==fpt-1'b1) begin
                            sample_count<=0;
                            if(tick!=16'hffff) tick<=tick+1'b1;
                            if(beat_pos==47) beat_pos<=0; else beat_pos<=beat_pos+1'b1;
                        end else sample_count<=sample_count+1'b1;
                    end
                    if(target_ready && (correct || expired)) begin
                        previous_target<=due; have_previous<=1;
                        if(correct) begin hits<=hits+1'b1; hit_pulse<=1; end
                        else begin missed<=missed+1'b1; miss_pulse<=1; end
                        if(!has_next) begin
                            running<=0; finished<=1;
                        end else index<=index+1'b1;
                    end
                    if(target_ready && press!=0 && !correct) begin
                        if(wrong!=16'hffff) wrong<=wrong+1'b1;
                        wrong_pulse<=1;
                    end
                end
            end
        end
    end
endmodule

