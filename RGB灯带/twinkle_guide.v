`timescale 1ns/1ps
// First two phrases of Twinkle: C C G G A A G-- F F E E D D C--.
// Default 120BPM, 50ms gap, restarts when guide mode is entered.
module twinkle_guide #(parameter integer TICK_CYCLES=50000)(
 input wire clk,rst_n,enable,
 output reg [11:0] target_keys
);
 reg [31:0] tick_count;
 reg [9:0] elapsed;
 reg [3:0] step;
 reg [3:0] slot;
 wire [9:0] duration=(step==6 || step==13)?10'd1000:10'd500;
 always @* begin
  case(step)
   0,1,13:slot=0;2,3,6:slot=7;4,5:slot=9;
   7,8:slot=5;9,10:slot=4;11,12:slot=2;default:slot=0;
  endcase
  target_keys=0;
  if(enable && elapsed<duration-10'd50)target_keys[slot]=1'b1;
 end
 always @(posedge clk or negedge rst_n) begin
  if(!rst_n)begin tick_count<=0;elapsed<=0;step<=0;end
  else if(!enable)begin tick_count<=0;elapsed<=0;step<=0;end
  else if(tick_count==TICK_CYCLES-1)begin
   tick_count<=0;
   if(elapsed==duration-1'b1)begin elapsed<=0;step<=step==13 ? 4'd0 : step+1'b1;end
   else elapsed<=elapsed+1'b1;
  end else tick_count<=tick_count+1'b1;
 end
endmodule
