`timescale 1ns/1ps
// Ordered events: equal starts form a chord; durations may overlap.
module game_song_bank (
 input wire clk,rst_n,locked,input wire [3:0] song,
 input wire [7:0] index,read_index,display_index,output wire [35:0] display_event,
 output wire [15:0] next_start,input wire load_begin,load_write,load_commit,download_available,
 input wire [7:0] load_count,load_addr,input wire [15:0] load_fpt,load_start,
 input wire [7:0] load_duration,input wire [6:0] load_pitch,
 output wire [7:0] count,output wire [15:0] fpt,start_tick,
 output wire [7:0] duration,output wire [6:0] pitch,next_pitch,
 output wire next_valid,event_ready,custom_valid,output reg load_error
);
 localparam [3:0] DOWNLOAD_SONG=4'd8;
 wire select_download=(song==DOWNLOAD_SONG);
 reg custom_committed;
 // SA and any incomplete download must hide the previous practice RAM immediately.
 assign custom_valid=custom_committed && download_available;
 reg [30:0] judge_mem[0:255] /* synthesis syn_ramstyle="block_ram" */;
 reg [30:0] display_mem[0:255] /* synthesis syn_ramstyle="block_ram" */;
 reg [30:0] judge_word,display_word;
 reg [7:0] fetched_index,builtin_index_q;reg [3:0] builtin_song_q;
 reg loading,bad;reg [7:0] expected,received;
 reg [15:0] custom_fpt,last_start;reg [127:0] chord_pitches;reg [3:0] chord_count;
 wire same_start=(received!=0 && load_start==last_start);
 wire good_event=loading && received<expected && load_addr==received &&
  load_start!=0 && load_start<=32767 && load_duration!=0 &&
  (received==0 || load_start>=last_start) &&
  (!same_start || (!chord_pitches[load_pitch] && chord_count<12));
 wire write_event=rst_n && !locked && !load_begin && load_write && good_event;
 wire [30:0] write_data={load_start,load_duration,load_pitch};
 always @(posedge clk) begin
  if(write_event) begin judge_mem[received]<=write_data;display_mem[received]<=write_data;end
  judge_word<=judge_mem[read_index];display_word<=display_mem[display_index];
 end
 wire [9:0] builtin_base;wire [7:0] builtin_count;wire [15:0] builtin_fpt;
 wire [35:0] builtin_word,builtin_display;
 practice_song_info info(.song(song),.base(builtin_base),.count(builtin_count),.fpt(builtin_fpt));
 practice_song_rom rom(.clk(clk),.addr(builtin_base+{2'd0,read_index}),
  .display_addr(builtin_base+{2'd0,display_index}),.data(builtin_word),.display_data(builtin_display));
 always @(posedge clk or negedge rst_n) begin
  if(!rst_n)begin fetched_index<=255;builtin_index_q<=255;builtin_song_q<=15;end
  else begin fetched_index<=read_index;builtin_index_q<=read_index;builtin_song_q<=song;end
 end
 assign count=select_download ? (custom_valid?expected:8'd0) : builtin_count;
 assign fpt=select_download ? custom_fpt : builtin_fpt;
 assign start_tick=select_download ? judge_word[30:15] : builtin_word[35:20];
 assign duration=select_download ? judge_word[14:7] : builtin_word[19:12];
 assign pitch=select_download ? judge_word[6:0] : builtin_word[11:5];
 assign display_event=select_download ? {display_word,5'd25} : builtin_display;
 assign event_ready=select_download ? custom_valid && fetched_index==index && index<count :
  builtin_song_q==song && builtin_index_q==index && index<count;
 // Preview is now supplied by the multi-target judge.
 assign next_start=0;assign next_pitch=0;assign next_valid=0;
 always @(posedge clk or negedge rst_n) begin
  if(!rst_n)begin
   loading<=0;bad<=0;expected<=0;received<=0;custom_fpt<=500;last_start<=0;
   chord_pitches<=0;chord_count<=0;custom_committed<=0;load_error<=0;
  end else if(load_begin || load_write || load_commit)begin
   if(locked)load_error<=1;
   else if(load_begin)begin
    custom_committed<=0;received<=0;last_start<=0;chord_pitches<=0;chord_count<=0;
    expected<=load_count;custom_fpt<=load_fpt;
    bad<=load_count==0 || load_fpt==0 || load_fpt>32767;
    loading<=1;load_error<=load_count==0 || load_fpt==0 || load_fpt>32767;
   end else if(load_write)begin
    if(!good_event)begin bad<=1;load_error<=1;custom_committed<=0;end
    else begin
     last_start<=load_start;received<=received+1'b1;
     if(same_start)begin chord_pitches[load_pitch]<=1;chord_count<=chord_count+1'b1;end
     else begin chord_pitches<=128'd1<<load_pitch;chord_count<=1;end
    end
   end else if(load_commit)begin
    custom_committed<=loading && !bad && received==expected;
    load_error<=!loading || bad || received!=expected;loading<=0;
   end
  end
 end
endmodule
