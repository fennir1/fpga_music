`timescale 1ns/1ps
// Logically concurrent note targets, evaluated by one time-shared scanner.
// Each physical onset retains its sample timestamp; no midpoint clipping.
module game_core #(
 parameter integer FAIL_LIMIT=5,parameter integer EVENT_FIFO_DEPTH=16
)(
 input wire clk,rst_n,sample_ce,start,stop,mode,paused,
 input wire [1:0] setting,input wire [7:0] song_count,
 input wire [15:0] song_fpt,target_start,input wire [6:0] target_pitch,
 input wire event_ready,input wire [11:0] key_on,
 input wire [83:0] key_notes,onset_notes,
 output wire [7:0] read_index,output reg [7:0] index,
 output reg [6:0] head_pitch,head_preview,output reg head_preview_valid,
 input wire [7:0] display_index,output wire display_active,
 output reg running,finished,output reg [15:0] tick,hits,wrong,missed,combo,max_combo,
 output reg [7:0] fail_streak,output reg hit_pulse,wrong_pulse,miss_pulse,
 output reg [2:0] fault,output reg [11:0] target_mask,output reg [3:0] preview_key,
 output reg [15:0] ticks_to_target,output reg [5:0] beat_pos,
 output reg target_active,output reg [11:0] feedback_mask,output reg [1:0] feedback
);
 localparam integer PTR_W=$clog2(EVENT_FIFO_DEPTH);
 localparam [PTR_W:0] FIFO_CAPACITY={1'b1,{PTR_W{1'b0}}};
 localparam [3:0] IDLE=0,LOAD_ADDR=1,LOAD_WAIT=2,LOAD_DATA=3,LOAD_STORE=4,
  SCAN_BEGIN=5,SCAN_ADDR=6,SCAN_WAIT=7,SCAN_EVAL=8,SCAN_DONE=9,SCAN_COMPARE=10;
 reg [3:0] state;
 reg active_mode,head_ready,refresh_needed,frame_event;
 reg [7:0] count_latched,load_index,scan_index;
 reg [15:0] fpt,sample_count;
 reg [31:0] now_sample,window_samples,head_due;
 reg [13:0] feedback_left;
 reg [54:0] load_word;
 wire [31:0] load_due=target_start*fpt;
 // Payload RAM is initialized sequentially at launch, never globally reset.
 // [54:23] due in audio samples, [22:7] start tick, [6:0] MIDI pitch.
 reg [54:0] target_mem[0:255] /* synthesis syn_ramstyle="block_ram" */;
 // Status bit 0 = resolved, bit 1 = active hint. Two read ports may be
 // replicated by synthesis; no reset tree is attached to the memory contents.
 reg [1:0] status_mem[0:255];
 reg [54:0] word_q;reg [1:0] status_q,display_status;
 wire [31:0] word_due=word_q[54:23];
 wire [15:0] word_tick=word_q[22:7];
 wire [6:0] word_pitch=word_q[6:0];
 assign read_index=load_index;
 assign display_active=running && head_ready && !paused && display_status[1];
 wire evaluating=running && !paused && !start && !stop && state==SCAN_EVAL;

 reg [127:0] event_fifo[0:EVENT_FIFO_DEPTH-1];
 reg [PTR_W-1:0] write_ptr,read_ptr;reg [PTR_W:0] queued;
 reg [31:0] event_sample;reg [11:0] remaining_keys;reg [83:0] event_notes;
 reg event_had_window;
 wire enqueue=running && !paused && !start && !stop && key_on!=0;
 wire pop_event=running && !paused && !start && !stop && state==SCAN_BEGIN &&
  head_ready && !refresh_needed && queued!=0;
 wire fifo_overflow=enqueue && queued==FIFO_CAPACITY && !pop_event;
 wire push_event=enqueue && !fifo_overflow;
 always @(posedge clk)if(push_event)event_fifo[write_ptr]<={now_sample,key_on,onset_notes};
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin write_ptr<=0;read_ptr<=0;queued<=0;end
  else if(start || stop || !running)begin write_ptr<=0;read_ptr<=0;queued<=0;end
  else begin
   if(push_event)write_ptr<=write_ptr+1'b1;
   if(pop_event)read_ptr<=read_ptr+1'b1;
   case({push_event,pop_event})
    2'b10:queued<=queued+1'b1;2'b01:queued<=queued-1'b1;default:begin end
   endcase
  end
 end

 reg pass_found,pass_preview_found,pass_active;
 reg [31:0] pass_due,pass_previous_due;
 reg [15:0] pass_tick;
 reg [7:0] pass_index,pass_group_start;
 reg [6:0] pass_pitch,pass_preview;
 reg [11:0] pass_mask,pass_preview_mask;
 reg [83:0] map_notes;
 wire [7:0] group_start_now=(scan_index==0 || word_due!=pass_previous_due)?scan_index:pass_group_start;
 wire [31:0] prospective_head=pass_found?pass_due:word_due;
 wire [31:0] left_edge=word_due>window_samples?word_due-window_samples:32'd0;
 wire [31:0] right_edge=word_due+window_samples;
 reg [31:0] left_q,right_q;
 reg event_window,hint_window,expired_q;
 // Drain timestamped inputs before applying a timeout at the current time.
 wire expires=expired_q && queued==0 && !enqueue;
 reg [11:0] pitch_matches,live_matches;integer k;
 reg [11:0] pitch_matches_q,live_matches_q;
 always @*begin
  pitch_matches=0;live_matches=0;
  for(k=0;k<12;k=k+1)begin
   pitch_matches[k]=remaining_keys[k] && event_notes[k*7+:7]==word_pitch;
   live_matches[k]=map_notes[k*7+:7]==word_pitch;
  end
 end
 function [11:0] lowest_bit;
  input [11:0] mask;
  begin lowest_bit=mask & (~mask+12'd1);end
 endfunction
 function [3:0] first_key;
  input [11:0] mask;integer j;
  begin first_key=15;for(j=11;j>=0;j=j-1)if(mask[j])first_key=j[3:0];end
 endfunction
 wire accepts=frame_event && !status_q[0] && event_window && pitch_matches_q!=0;
 wire [11:0] accepted_key=lowest_bit(pitch_matches_q);
 wire store_target=rst_n && !start && !stop && running && !paused && state==LOAD_STORE;
 wire store_status=store_target || (evaluating && (accepts || expires || !frame_event));
 wire [7:0] status_write_address=store_target?load_index:scan_index;
 wire [1:0] status_write_data=store_target?2'b00:(accepts || expires)?2'b01:
  {(!status_q[0] && hint_window),status_q[0]};
 always @(posedge clk)begin
  word_q<=target_mem[scan_index];status_q<=status_mem[scan_index];
  display_status<=status_mem[display_index];
  if(store_target)target_mem[load_index]<=load_word;
  if(store_status)status_mem[status_write_address]<=status_write_data;
 end

 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   state<=IDLE;active_mode<=0;head_ready<=0;refresh_needed<=1;frame_event<=0;
   count_latched<=0;load_index<=0;scan_index<=0;fpt<=500;sample_count<=0;
   now_sample<=0;window_samples<=14400;head_due<=0;load_word<=0;feedback_left<=0;
   event_sample<=0;remaining_keys<=0;event_notes<=0;event_had_window<=0;
   pass_found<=0;pass_preview_found<=0;pass_active<=0;pass_due<=0;pass_previous_due<=0;
   pass_tick<=0;pass_index<=0;pass_group_start<=0;pass_pitch<=0;pass_preview<=0;
   pass_mask<=0;pass_preview_mask<=0;map_notes<=0;index<=0;
   left_q<=0;right_q<=0;event_window<=0;hint_window<=0;expired_q<=0;
   pitch_matches_q<=0;live_matches_q<=0;
   head_pitch<=0;head_preview<=0;head_preview_valid<=0;
   running<=0;finished<=0;tick<=0;hits<=0;wrong<=0;missed<=0;combo<=0;max_combo<=0;
   fail_streak<=0;hit_pulse<=0;wrong_pulse<=0;miss_pulse<=0;fault<=0;
   target_mask<=0;preview_key<=15;ticks_to_target<=0;beat_pos<=0;target_active<=0;
   feedback_mask<=0;feedback<=0;
  end else begin
   hit_pulse<=0;wrong_pulse<=0;miss_pulse<=0;
   if(sample_ce && !paused && feedback_left!=0)begin
    feedback_left<=feedback_left-1'b1;
    if(feedback_left==1)begin feedback<=0;feedback_mask<=0;end
   end
   if(stop)begin
    state<=IDLE;running<=0;finished<=0;head_ready<=0;now_sample<=0;tick<=0;sample_count<=0;
    index<=0;fault<=0;target_mask<=0;target_active<=0;preview_key<=15;
    head_preview_valid<=0;feedback<=0;feedback_mask<=0;feedback_left<=0;
   end else if(start)begin
    state<=LOAD_ADDR;active_mode<=mode;count_latched<=song_count;load_index<=0;
    head_ready<=0;refresh_needed<=1;now_sample<=0;tick<=0;sample_count<=0;beat_pos<=0;
    fpt<=mode?song_fpt:setting==0?song_fpt+(song_fpt>>1):
     setting==2?song_fpt-(song_fpt>>2):song_fpt;
    window_samples<=setting==0?32'd19200:setting==2?32'd9600:32'd14400;
    running<=song_count!=0 && song_fpt!=0;finished<=0;fault<=song_count==0 || song_fpt==0?1:0;
    hits<=0;wrong<=0;missed<=0;combo<=0;max_combo<=0;fail_streak<=0;index<=0;
    target_mask<=0;target_active<=0;head_preview_valid<=0;preview_key<=15;
    feedback<=0;feedback_mask<=0;feedback_left<=0;
   end else if(running && !paused)begin
    // Guide freezes at the oldest incomplete chord; game always advances.
    // The launch preload is not included in the musical transport time.
    if(sample_ce && head_ready && (active_mode || now_sample<head_due))begin
     now_sample<=now_sample+1'b1;
     if(sample_count==fpt-1'b1)begin
      sample_count<=0;if(tick!=65535)tick<=tick+1'b1;
      beat_pos<=beat_pos==47?0:beat_pos+1'b1;
     end else sample_count<=sample_count+1'b1;
    end
    if(fifo_overflow)begin running<=0;finished<=1;fault<=5;state<=IDLE;end
    else case(state)
     LOAD_ADDR:state<=LOAD_WAIT;
     LOAD_WAIT:state<=LOAD_DATA;
     LOAD_DATA:if(event_ready)begin
      load_word<={load_due,target_start,target_pitch};state<=LOAD_STORE;
     end
     LOAD_STORE:begin
      if(load_index+9'd1>={1'b0,count_latched})state<=SCAN_BEGIN;
      else begin load_index<=load_index+1'b1;state<=LOAD_ADDR;end
     end
     SCAN_BEGIN:begin
      scan_index<=0;map_notes<=key_notes;pass_found<=0;pass_preview_found<=0;
      pass_active<=0;pass_mask<=0;pass_preview_mask<=0;pass_previous_due<=0;pass_group_start<=0;
      frame_event<=pop_event;
      if(pop_event)begin
       {event_sample,remaining_keys,event_notes}<=event_fifo[read_ptr];event_had_window<=0;
      end
      state<=SCAN_ADDR;
     end
     SCAN_ADDR:state<=SCAN_WAIT;
     SCAN_WAIT:begin left_q<=left_edge;right_q<=right_edge;state<=SCAN_COMPARE;end
     SCAN_COMPARE:begin
      event_window<=active_mode ? event_sample>=left_q && event_sample<=right_q :
       head_ready && word_due==head_due && event_sample>=word_due;
      hint_window<=active_mode ? now_sample>=left_q && now_sample<=right_q :
       word_due==prospective_head && now_sample>=word_due;
      expired_q<=!frame_event && active_mode && !status_q[0] && now_sample>right_q;
      pitch_matches_q<=pitch_matches;live_matches_q<=live_matches;state<=SCAN_EVAL;
     end
     SCAN_EVAL:begin
      if(frame_event)begin
       if(!status_q[0] && event_window)event_had_window<=1;
       if(accepts)begin
        remaining_keys<=remaining_keys & ~accepted_key;
        hits<=hits+1'b1;combo<=combo+1'b1;fail_streak<=0;hit_pulse<=1;
        if(combo>=max_combo)max_combo<=combo+1'b1;
        feedback<=1;feedback_mask<=feedback==1?feedback_mask|accepted_key:accepted_key;feedback_left<=9600;
       end
      end else begin
       pass_previous_due<=word_due;pass_group_start<=group_start_now;
       if(expires)begin
        missed<=missed+1'b1;combo<=0;miss_pulse<=1;feedback<=3;feedback_mask<=live_matches_q;feedback_left<=9600;
        if(fail_streak!=255)fail_streak<=fail_streak+1'b1;
        if(FAIL_LIMIT!=0 && {24'd0,fail_streak}>=FAIL_LIMIT-1)begin
         running<=0;finished<=1;fault<=4;state<=IDLE;
        end
       end else if(!status_q[0])begin
        if(!pass_found)begin
         pass_found<=1;pass_due<=word_due;pass_tick<=word_tick;
         pass_index<=group_start_now;pass_pitch<=word_pitch;
        end else if(!pass_preview_found && word_due!=pass_due)begin
         pass_preview_found<=1;pass_preview<=word_pitch;pass_preview_mask<=live_matches_q;
        end
        if(hint_window)begin pass_active<=1;pass_mask<=pass_mask|live_matches_q;end
       end
      end
      // A failure assignment above must not be overwritten by scan advancement.
      if(!(expires && FAIL_LIMIT!=0 && {24'd0,fail_streak}>=FAIL_LIMIT-1))begin
       if(scan_index+9'd1>={1'b0,count_latched})state<=SCAN_DONE;
       else begin scan_index<=scan_index+1'b1;state<=SCAN_ADDR;end
      end
     end
     SCAN_DONE:begin
      if(frame_event)begin
       if(remaining_keys!=0 && event_had_window)begin
        wrong<=wrong+1'b1;wrong_pulse<=1;combo<=0;feedback<=2;
        feedback_mask<=remaining_keys;feedback_left<=9600;
        if(active_mode)begin
         if(fail_streak!=255)fail_streak<=fail_streak+1'b1;
         if(FAIL_LIMIT!=0 && {24'd0,fail_streak}>=FAIL_LIMIT-1)begin running<=0;finished<=1;fault<=4;end
        end
       end
       refresh_needed<=1;
      end else begin
       refresh_needed<=0;head_ready<=1;target_mask<=pass_mask;target_active<=pass_active;
       head_preview<=pass_preview;head_preview_valid<=pass_preview_found;
       preview_key<=pass_preview_found?first_key(pass_preview_mask):4'd15;
       if(pass_found)begin
        index<=pass_index;head_due<=pass_due;head_pitch<=pass_pitch;
        ticks_to_target<=tick<pass_tick?pass_tick-tick:16'd0;
       end else begin
        running<=0;finished<=1;index<=count_latched-1'b1;target_mask<=0;
        target_active<=0;head_preview_valid<=0;preview_key<=15;ticks_to_target<=0;
       end
      end
      state<=SCAN_BEGIN;
     end
     default:state<=SCAN_BEGIN;
    endcase
   end
  end
 end
`ifndef SYNTHESIS
 initial if(EVENT_FIFO_DEPTH<2 || (EVENT_FIFO_DEPTH&(EVENT_FIFO_DEPTH-1))!=0)
  $fatal(1,"EVENT_FIFO_DEPTH must be a power of two >=2");
`endif
endmodule
