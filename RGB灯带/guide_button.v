`timescale 1ns/1ps
module guide_button #(parameter integer STABLE_CYCLES=250000)(
 input wire clk,rst_n,key_n, output reg guide_mode
);
 reg [1:0] sync;reg stable_n;reg [31:0] count;
 always @(posedge clk or negedge rst_n)begin
  if(!rst_n)begin sync<=3;stable_n<=1;count<=0;guide_mode<=0;end
  else begin
   sync<={sync[0],key_n};
   if(sync[1]==stable_n)count<=0;
   else if(count==STABLE_CYCLES-1)begin
    count<=0;stable_n<=sync[1];if(!sync[1])guide_mode<=!guide_mode;
   end else count<=count+1'b1;
  end
 end
endmodule
