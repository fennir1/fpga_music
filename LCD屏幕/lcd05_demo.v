`timescale 1ns/1ps
// Explicit test source. Never substitute this module for sensor/music status.
module lcd05_demo #(parameter integer CLK_HZ=50000000)(
 input wire clk,rst_n,output reg [6:0] volume,effect_percent,
 output reg [11:0] keys,output reg [2:0] tone,output reg [3:0] octave,
 output reg [1:0] effect,output reg vibrato,output reg signed [5:0] bend,
 output reg auto_play,scene,scene_valid,output reg [5:0] poly,action,held);
 reg [31:0] timer;reg [3:0] phase;
 always @(posedge clk or negedge rst_n)
  if(!rst_n)begin timer<=0;phase<=0;end
  else if(timer==CLK_HZ*2-1)begin timer<=0;phase<=(phase==9)?0:phase+1'b1;end
  else timer<=timer+1'b1;
 always @*begin
  volume=75;effect_percent=80;keys=12'h052;tone=7;octave=4;effect=2;
  vibrato=0;bend=0;auto_play=0;scene=0;scene_valid=1;poly=3;held=0;action=0;
  // One pulse on phase entry. No permanently asserted fake highlight flags.
  case(phase)
   0:begin keys=0;poly=0;end
   1:begin volume=62;if(timer==0)action[0]=1;end
   2:begin tone=3;if(timer==0)action[1]=1;end
   3:begin octave=5;if(timer==0)action[2]=1;end
   4:begin effect=1;effect_percent=35;if(timer==0)action[3]=1;end
   5:begin effect=3;effect_percent=55;if(timer==0)action[3]=1;end
   6:begin vibrato=1;held[4]=(timer<CLK_HZ);if(timer==0)action[4]=1;end
   7:begin bend=2;if(timer==0 || timer==CLK_HZ/5 || timer==CLK_HZ/5*2 ||
     timer==CLK_HZ/5*3 || timer==CLK_HZ/5*4)action[5]=1;end
   8:begin auto_play=1;scene=1;end
   9:begin auto_play=1;scene=0;keys=12'h080;poly=1;end
  endcase
 end
endmodule
