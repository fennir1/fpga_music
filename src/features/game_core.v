`timescale 1ns/1ps
// Pipelined physical-onset judge. Key events retain their arrival sample time.
// Live key_notes drive hints; onset_notes are the latched notes actually sounded.
module game_core #(parameter integer FAIL_LIMIT=5,parameter integer EVENT_FIFO_DEPTH=8)(
 input wire clk,rst_n,sample_ce,start,stop,mode,paused,
 input wire [1:0] setting,input wire [7:0] song_count,
 input wire [15:0] song_fpt,target_start,next_start,
 input wire [7:0] target_duration,input wire [6:0] target_pitch,preview_pitch,
 input wire preview_valid,event_ready,input wire [11:0] key_on,
 input wire [83:0] key_notes,onset_notes,output reg [7:0] index,
 output reg running,finished,output reg [15:0] tick,hits,wrong,missed,combo,max_combo,
 output reg [7:0] fail_streak,output reg hit_pulse,wrong_pulse,miss_pulse,
 output reg [2:0] fault,output reg [11:0] target_mask,output reg [3:0] preview_key,
 output reg [15:0] ticks_to_target,output reg [5:0] beat_pos,
 output reg target_active,output reg [11:0] feedback_mask,output reg [1:0] feedback
);
 localparam integer PTR_W=$clog2(EVENT_FIFO_DEPTH);
 localparam [PTR_W:0] FIFO_CAPACITY={1'b1,{PTR_W{1'b0}}};
 localparam [2:0] W_IDLE=0,W_PRODUCT=1,W_SUM=2,W_MID=3,W_SELECT=4,W_READY=5;
 localparam [2:0] J_IDLE=0,J_MATCH=1,J_DECIDE=2,J_COMMIT=3;
 localparam [1:0] NONE=0,HIT=1,WRONG=2,MISS=3;
 reg active_mode;reg [15:0] sample_count,fpt;reg [7:0] count_latched;
 reg [31:0] window_samples,previous_due,now_sample;reg have_previous;
 reg [13:0] feedback_left;

 // Bounded 7-bit MIDI modulo 12: two small additions, no general divider.
 function [3:0] pitch_class;
  input [6:0] n;reg [3:0] high_mod;reg [4:0] sum;
  begin
   case(n[6:4])
    0,3,6:high_mod=0;1,4,7:high_mod=4;default:high_mod=8;
   endcase
   sum={1'b0,n[3:0]}+{1'b0,high_mod};
   if(sum>=5'd12)sum=sum-5'd12;
   pitch_class=sum[3:0];
  end
 endfunction
 function [3:0] first_key;
  input [11:0] m;reg [3:0] nibble,base;reg [1:0] low;
  begin
   if(|m[3:0])begin nibble=m[3:0];base=0;end
   else if(|m[7:4])begin nibble=m[7:4];base=4;end
   else begin nibble=m[11:8];base=8;end
   casez(nibble)4'b???1:low=0;4'b??10:low=1;4'b?100:low=2;default:low=3;endcase
   first_key=(m==0)?4'd15:(base+{2'd0,low});
  end
 endfunction
 reg [83:0] map_notes_q;reg [6:0] map_target_q,map_preview_q;
 reg [7:0] map_index_q;reg map_preview_valid,map_valid,pc_valid,hint_valid;
 reg [47:0] key_pc;
 reg [3:0] target_pc,preview_pc;
 reg [11:0] hint_match,preview_match;
 reg [7:0] pc_index,hint_index;
 reg pc_preview_valid;
 integer k;integer m;
 // The live octave mapper ends here. Pitch-class equality and priority encoding
 // end at different registers; they cannot feed index/statistics combinationally.
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   map_notes_q<=0;map_target_q<=0;map_preview_q<=0;map_index_q<=255;
   map_preview_valid<=0;map_valid<=0;pc_valid<=0;hint_valid<=0;
   key_pc<=0;target_pc<=0;preview_pc<=0;hint_match<=0;preview_match<=0;
   pc_index<=255;hint_index<=255;pc_preview_valid<=0;target_mask<=0;preview_key<=15;
  end else begin
   map_notes_q<=key_notes;map_target_q<=target_pitch;map_preview_q<=preview_pitch;
   map_index_q<=index;map_preview_valid<=preview_valid;map_valid<=event_ready;
   pc_valid<=map_valid;hint_valid<=pc_valid;
   for(k=0;k<12;k=k+1)begin
    key_pc[k*4+:4]<=pitch_class(map_notes_q[k*7+:7]);
    hint_match[k]<=key_pc[k*4+:4]==target_pc;
    preview_match[k]<=pc_preview_valid && key_pc[k*4+:4]==preview_pc;
   end
   target_pc<=pitch_class(map_target_q);preview_pc<=pitch_class(map_preview_q);
   pc_preview_valid<=map_preview_valid;pc_index<=map_index_q;hint_index<=pc_index;
   target_mask<=(hint_valid&&hint_index==index)?hint_match:12'd0;
   preview_key<=(hint_valid&&hint_index==index)?first_key(preview_match):4'd15;
  end
 end

 // Per-target metadata preparation. No wide boundary arithmetic is in the
 // continuously evaluated key-to-score or due-to-LED path.
 reg [2:0] window_state;
 reg [7:0] window_index;
 reg window_valid,window_preview,window_previous;
 reg [15:0] start_q,next_start_q,fpt_q;
 reg [6:0] pitch_q;
 reg [31:0] due,next_due,previous_q,window_q;
 reg [31:0] nominal_left,nominal_right,left_edge,right_edge,previous_mid,next_mid;
 reg [32:0] previous_sum,next_sum;
 wire judge_ready=window_valid && window_index==index;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   window_state<=W_IDLE;window_index<=255;window_valid<=0;
   window_preview<=0;window_previous<=0;start_q<=0;next_start_q<=0;fpt_q<=0;
   pitch_q<=0;due<=0;next_due<=0;previous_q<=0;window_q<=0;
   nominal_left<=0;nominal_right<=0;left_edge<=0;right_edge<=0;
   previous_mid<=0;next_mid<=0;previous_sum<=0;next_sum<=0;
  end else if(start||stop||!running)begin
   window_state<=W_IDLE;window_valid<=0;window_index<=index;
  end else if(window_index!=index)begin
   window_state<=W_IDLE;window_valid<=0;window_index<=index;
  end else if(!paused)begin
   case(window_state)
    W_IDLE:if(event_ready)begin
     start_q<=target_start;next_start_q<=next_start;fpt_q<=fpt;pitch_q<=target_pitch;
     window_preview<=preview_valid;window_previous<=have_previous;
     previous_q<=previous_due;window_q<=window_samples;window_state<=W_PRODUCT;
    end
    W_PRODUCT:begin due<=start_q*fpt_q;next_due<=next_start_q*fpt_q;window_state<=W_SUM;end
    W_SUM:begin
     nominal_left<=due>window_q?due-window_q:32'd0;
     nominal_right<=due+window_q;
     previous_sum<={1'b0,previous_q}+{1'b0,due};
     next_sum<={1'b0,due}+{1'b0,next_due};window_state<=W_MID;
    end
    W_MID:begin previous_mid<=previous_sum[32:1]+32'd1;
     next_mid<=next_sum[32:1];window_state<=W_SELECT;end
    W_SELECT:begin
     left_edge<=window_previous&&previous_mid>nominal_left?previous_mid:nominal_left;
     right_edge<=window_preview&&next_mid<nominal_right?next_mid:nominal_right;
     window_valid<=1;window_state<=W_READY;
    end
    default:begin end
   endcase
  end
 end
 reg time_eligible,time_expired,time_valid;
 // Registered UI and timeout predicates. The event judge uses its own timestamp.
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin target_active<=0;ticks_to_target<=0;time_eligible<=0;time_expired<=0;time_valid<=0;end
  else begin
   time_valid<=judge_ready;
   time_eligible<=active_mode?(now_sample>=left_edge && now_sample<=right_edge):tick>=start_q;
   time_expired<=active_mode && now_sample>right_edge;
   target_active<=running&&!paused&&!start&&!stop&&judge_ready&&time_valid&&time_eligible;
   ticks_to_target<=running&&judge_ready&&tick<start_q?start_q-tick:16'd0;
  end
 end

 // FIFO entries are {arrival sample time, physical onset mask, latched MIDI notes}.
 // No reset on payload registers. The pointers/count invalidate all old entries.
 reg [127:0] event_fifo[0:EVENT_FIFO_DEPTH-1];
 reg [PTR_W-1:0] write_ptr,read_ptr;
 reg [PTR_W:0] queued;
 reg [2:0] judge_state;
 reg [31:0] event_sample;
 reg [11:0] event_keys,match_bits;
 reg [83:0] event_notes;
 reg event_eligible,event_late,event_one;
 reg [1:0] decision;
 reg decision_consumes;
 reg [11:0] decision_mask;
 wire commit=judge_state==J_COMMIT && running && !paused && !start && !stop;
 wire pop_event=commit && decision_consumes;
 wire enqueue=running&&!paused&&!start&&!stop&&key_on!=0;
 wire fifo_overflow=enqueue && queued==FIFO_CAPACITY && !pop_event;
 wire push_event=enqueue&&!fifo_overflow;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin write_ptr<=0;read_ptr<=0;queued<=0;end
  else if(start||stop||!running)begin write_ptr<=0;read_ptr<=0;queued<=0;end
  else begin
   if(push_event)begin event_fifo[write_ptr]<={now_sample,key_on,onset_notes};write_ptr<=write_ptr+1'b1;end
   if(pop_event)read_ptr<=read_ptr+1'b1;
   case({push_event,pop_event})2'b10:queued<=queued+1'b1;2'b01:queued<=queued-1'b1;default:begin end endcase
  end
 end
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   judge_state<=J_IDLE;event_sample<=0;event_keys<=0;event_notes<=0;
   match_bits<=0;event_eligible<=0;event_late<=0;event_one<=0;
   decision<=NONE;decision_consumes<=0;decision_mask<=0;
  end else if(start||stop||!running)begin judge_state<=J_IDLE;decision<=NONE;decision_consumes<=0;end
  else if(!paused)begin
   case(judge_state)
    J_IDLE:if(judge_ready)begin
     if(queued!=0)begin
      {event_sample,event_keys,event_notes}<=event_fifo[read_ptr];judge_state<=J_MATCH;
     end else if(time_valid&&time_expired)begin
      decision<=MISS;decision_consumes<=0;decision_mask<=target_mask;judge_state<=J_COMMIT;
     end
    end
    J_MATCH:begin
     for(m=0;m<12;m=m+1)
      match_bits[m]<=event_keys[m] && event_notes[m*7+:7]==pitch_q;
     event_one<=(event_keys&(event_keys-12'd1))==0;
     event_eligible<=active_mode?(event_sample>=left_edge&&event_sample<=right_edge):event_sample>=due;
     event_late<=active_mode&&event_sample>right_edge;judge_state<=J_DECIDE;
    end
    J_DECIDE:begin
     decision_consumes<=!event_late;
     if(event_late)begin decision<=MISS;decision_mask<=target_mask;end
     else if(event_eligible && event_one && |match_bits)begin decision<=HIT;decision_mask<=target_mask;end
     else if(event_eligible)begin decision<=WRONG;decision_mask<=event_keys;end
     else begin decision<=NONE;decision_mask<=0;end
     judge_state<=J_COMMIT;
    end
    default:judge_state<=J_IDLE;
   endcase
  end
 end
 wire has_next={1'b0,index}+9'd1<{1'b0,count_latched};
 task advance;begin
  previous_due<=due;have_previous<=1;
  if(!has_next)begin running<=0;finished<=1;end else index<=index+1'b1;
 end endtask
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin
   now_sample<=0;index<=0;running<=0;finished<=0;tick<=0;hits<=0;wrong<=0;missed<=0;
   combo<=0;max_combo<=0;fail_streak<=0;hit_pulse<=0;wrong_pulse<=0;miss_pulse<=0;
   fault<=0;active_mode<=0;sample_count<=0;fpt<=500;count_latched<=0;
   beat_pos<=0;window_samples <= 32'd14400;previous_due<=0;have_previous<=0;
   feedback_mask<=0;feedback<=0;feedback_left<=0;
  end else begin
   hit_pulse<=0;wrong_pulse<=0;miss_pulse<=0;
   if(sample_ce&&!paused&&feedback_left!=0)begin
    feedback_left<=feedback_left-1'b1;
    if(feedback_left==1)begin feedback<=0;feedback_mask<=0;end
   end
   if(stop)begin
    now_sample<=0;index<=0;tick<=0;sample_count<=0;running<=0;finished<=0;fault<=0;
    feedback<=0;feedback_mask<=0;feedback_left<=0;
   end else if(start)begin
    now_sample<=0;index<=0;tick<=0;sample_count<=0;hits<=0;wrong<=0;missed<=0;
    combo<=0;max_combo<=0;fail_streak<=0;finished<=0;beat_pos<=0;
    active_mode<=mode;have_previous<=0;count_latched<=song_count;
    fpt<=mode?song_fpt:setting==0?song_fpt+(song_fpt>>1):setting==2?song_fpt-(song_fpt>>2):song_fpt;
    window_samples <= setting==0 ? 32'd19200 :
                  setting==2 ? 32'd9600 :
                               32'd14400;
    fault<=(song_count==0||song_fpt==0)?1:0;running<=song_count!=0&&song_fpt!=0;
    feedback<=0;feedback_mask<=0;feedback_left<=0;
   end else if(running&&!paused)begin
    // Preserve the guide transport's wait-at-target behavior.
    if(sample_ce&&(active_mode||!event_ready||tick<target_start))begin
     now_sample<=now_sample+1'b1;
     if(sample_count==fpt-1'b1)begin
      sample_count<=0;if(tick!=16'hffff)tick<=tick+1'b1;
      if(beat_pos==47)beat_pos<=0;else beat_pos<=beat_pos+1'b1;
     end else sample_count<=sample_count+1'b1;
    end
    if(fifo_overflow)begin running<=0;finished<=1;fault<=5;end
    else if(commit)begin
     if(decision==HIT)begin
      hits<=hits+1'b1;hit_pulse<=1;combo<=combo+1'b1;fail_streak<=0;
      if(combo>=max_combo)max_combo<=combo+1'b1;
      feedback<=1;feedback_mask<=decision_mask;feedback_left<=9600;advance;
     end else if(decision==WRONG || decision==MISS)begin
      if(decision==MISS)begin missed<=missed+1'b1;miss_pulse<=1;feedback<=3;end
      else begin wrong<=wrong+1'b1;wrong_pulse<=1;feedback<=2;end
      feedback_mask<=decision_mask;feedback_left<=9600;combo<=0;
      if(active_mode)begin
       fail_streak<=fail_streak+1'b1;advance;
       if(FAIL_LIMIT!=0&&{24'd0,fail_streak}>=FAIL_LIMIT-1)begin running<=0;finished<=1;fault<=4;end
      end
     end
    end
   end
  end
 end
`ifndef SYNTHESIS
 initial if(EVENT_FIFO_DEPTH<2 || (EVENT_FIFO_DEPTH&(EVENT_FIFO_DEPTH-1))!=0)
  $fatal(1,"EVENT_FIFO_DEPTH must be a power of two >=2");
`endif
endmodule
