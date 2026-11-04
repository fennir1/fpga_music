`timescale 1ns/1ps
module tb_audio_capacity;
 reg clk=0;always #10 clk=~clk;
 reg rst_n=0,ce=0;reg[31:0] trigger=0;
 wire signed[15:0] sample,guitar_sample;
 wire valid,guitar_valid,busy,overrun,alignment;
 wire[31:0] active;wire[7:0] guitar_active;
 poly_voice_square #(.VOICE_COUNT(32),.VOICES_PER_ENGINE(4)) engine(
  .clk(clk),.rst_n(rst_n),.sample_ce(ce),.note_gate(32'hffffffff),.note_trigger(trigger),
  .freq_words({32{32'd39370534}}),.velocities({32{7'd96}}),.timbre_sel(3'd6),.custom_brightness(7'd96),
  .sample_out(sample),.sample_valid(valid),.voice_active(active),.voice_busy(),.busy(busy),
  .overrun(overrun),.alignment_error(alignment),.voice_samples_debug(),.voice_valid_debug());
 guitar_engine #(.STRINGS(8)) guitar(.clk(clk),.rst_n(rst_n),.sample_ce(ce),
  .voice_gate(8'hff),.voice_trigger(trigger[7:0]),.voice_notes({8{7'd60}}),.voice_velocities({8{7'd96}}),
  .sample_out(guitar_sample),.sample_valid(guitar_valid),.string_active(guitar_active));
 integer synth_count=0,guitar_count=0,frame;
 reg synth_sound=0,guitar_sound=0;
 initial begin
  $dumpfile("build/tb_audio_capacity.vcd");
  $dumpvars(0,tb_audio_capacity);
 end
 always @(posedge clk)if(rst_n)begin
  if(valid)begin synth_count=synth_count+1;if(sample!=0)synth_sound=1;end
  if(guitar_valid)begin guitar_count=guitar_count+1;if(guitar_sample!=0)guitar_sound=1;end
  if(overrun || alignment)$fatal(1,"32 voice scheduling overrun");
 end
 initial begin
  repeat(5)@(negedge clk);rst_n=1;
  for(frame=0;frame<24;frame=frame+1)begin
   @(negedge clk);ce=1;trigger=(frame==0)?32'hffffffff:32'd0;
   @(negedge clk);ce=0;trigger=0;repeat(1039)@(negedge clk);
  end
  if(synth_count!=24 || guitar_count!=24)$fatal(1,"valid cadence synth=%0d guitar=%0d",synth_count,guitar_count);
  if(!synth_sound || !guitar_sound)$fatal(1,"silent source synth=%0d guitar=%0d active=%h guitar_active=%h",synth_sound,guitar_sound,active,guitar_active);
  if(active!=32'hffffffff || guitar_active!=8'hff)$fatal(1,"voice activation");
  $display("ALL PASS: 32 voice test preset and 8 guitar slots, 48kHz schedule and one valid/frame");$finish;
 end
 initial begin #10000000;$fatal(1,"timeout");end
endmodule
