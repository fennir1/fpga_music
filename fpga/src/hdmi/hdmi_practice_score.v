`timescale 1ns/1ps
// Reuses the existing 688-bit staff payload and appends a session snapshot.
// Up to sixteen events starting at the oldest incomplete chord. Equal onsets
// share one staff column; low five payload bits carry column IDs in this view.
module hdmi_practice_score(
 input wire clk,rst_n,state_ready,
 input wire [3:0] song,input wire [7:0] index,count,
 input wire [15:0] tick,fpt,input wire [5:0] beat,
 input wire running,target_active,display_active,input wire [11:0] target_mask,
 input wire [6:0] target_pitch,input wire [83:0] key_notes,
 input wire [175:0] ui_state,
 output wire [7:0] display_index,input wire [35:0] display_event,
 output reg state_valid,output reg [863:0] state_data
);
 reg [1:0] phase;reg [3:0] slot,song_q;
 reg [7:0] page_base;
 reg [575:0] events;reg [15:0] valid_bits,active_bits;
 reg [15:0] previous_start;reg [4:0] column;
 wire [4:0] event_column=slot==0?5'd0:
  display_event[35:20]==previous_start?column:column+1'b1;
 assign display_index=page_base+{4'd0,slot};
 // Small sequential divider: avoid a variable combinational divider on
 // the 50 MHz display-state path. 48 kHz / 48 ticks gives BPM=60000/fpt.
 reg [15:0] bpm,divisor,quotient;
 reg [16:0] remainder;
 reg [4:0] divide_left;
 wire [16:0] trial={remainder[15:0],quotient[15]};
 wire take_bit=trial>={1'b0,divisor};
 wire [15:0] next_quotient={quotient[14:0],take_bit};
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin bpm<=120;divisor<=0;quotient<=0;remainder<=0;divide_left<=0;end
  else if(fpt!=divisor)begin
   divisor<=fpt;quotient<=60000;remainder<=0;divide_left<=fpt==0?0:16;
   if(fpt==0)bpm<=0;
  end else if(divide_left!=0)begin
   remainder<=take_bit?trial-{1'b0,divisor}:trial;
   quotient<=next_quotient;divide_left<=divide_left-1'b1;
   if(divide_left==1)bpm<=next_quotient;
  end
 end
 // MIDI / 12 - 1; current physical keyboard octave is captured alongside target.
 wire [6:0] played_octave_full=(key_notes[6:0]/7'd12)-7'd1;
 wire [3:0] played_octave=played_octave_full[3:0];
 wire [6:0] target_octave_full=(target_pitch/7'd12)-7'd1;
 wire [3:0] target_octave=target_octave_full[3:0];
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin phase<=0;slot<=0;page_base<=0;song_q<=15;
   events<=0;valid_bits<=0;active_bits<=0;previous_start<=0;column<=0;state_valid<=0;state_data<=0;end
  else if(song_q!=song || page_base!=index)begin
   song_q<=song;page_base<=index;slot<=0;phase<=0;valid_bits<=0;active_bits<=0;
   previous_start<=0;column<=0;
   // Do not let a new cursor briefly annotate the old song/page.
   state_valid<=0;
  end else case(phase)
   0:phase<=1;
   1:phase<=2;
   2:begin
    events[slot*36+:36]<={display_event[35:5],event_column};
    previous_start<=display_event[35:20];column<=event_column;
    valid_bits[slot]<=({1'b0,page_base}+{5'd0,slot})<{1'b0,count};
    active_bits[slot]<=display_index<count && display_active;
    if(slot==15)phase<=3;else begin slot<=slot+1'b1;phase<=0;end
   end
   3:if(state_ready)begin
    state_data<={ui_state,active_bits,1'b0,8'd0,target_active,running,bpm,song,beat,tick,
     3'd3,target_octave,played_octave,target_mask,4'd0,valid_bits,events};
    state_valid<=1;slot<=0;phase<=0;
   end
  endcase
 end
endmodule
