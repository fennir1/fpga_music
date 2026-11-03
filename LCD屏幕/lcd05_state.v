`timescale 1ns/1ps
// Same-clock actual applied parameters. action/held: volume,tone,octave,FX,vibrato,bend.
// Slider producer must filter noise; pulse action only for accepted control responses.
module lcd05_state #(parameter integer CLK_HZ=50000000,HOLD_CYCLES=CLK_HZ/5*4)(
 input wire clk,rst_n,input wire [6:0] volume,effect_percent,
 input wire [11:0] keys,input wire [2:0] tone,input wire [3:0] octave,
 input wire [1:0] effect,input wire vibrato,input wire signed [5:0] bend,
 input wire auto_play,scene,scene_valid,input wire [5:0] poly,action,held,
 output reg [79:0] state_bus);
 reg [31:0] hold_count[0:5];integer i;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)for(i=0;i<6;i=i+1)hold_count[i]<=0;
  else for(i=0;i<6;i=i+1)
   if(action[i] || held[i])hold_count[i]<=HOLD_CYCLES;
   else if(hold_count[i]!=0)hold_count[i]<=hold_count[i]-1'b1;
 end
 always @*begin
  state_bus=0;
  state_bus[24:18]=(volume>100)?7'd100:volume;
  state_bus[36:25]=keys;state_bus[39:37]=tone;
  state_bus[47:40]=(octave<=9)?8'd48+octave:8'h2d;
  state_bus[49:48]=effect;state_bus[56:50]=(effect_percent>100)?7'd100:effect_percent;
  state_bus[57]=vibrato;state_bus[58]=scene;state_bus[59]=scene_valid;state_bus[65:60]=poly;
  state_bus[70]=(hold_count[0]!=0);state_bus[66]=(hold_count[1]!=0);
  state_bus[67]=(hold_count[2]!=0);state_bus[68]=(hold_count[3]!=0);
  state_bus[69]=(hold_count[4]!=0);state_bus[71]=(hold_count[5]!=0);
  // Display saturates signed semitones to -9..+9. No claim about engine range.
  state_bus[77:72]=(bend>9)?6'sd9:((bend< -9)?-6'sd9:bend);
  state_bus[78]=auto_play;
 end
endmodule
