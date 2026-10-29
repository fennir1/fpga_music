`timescale 1ns/1ps
module tb_delay;
 reg clk=0;always #5 clk=~clk;
 reg rst=0,v=0;reg signed[15:0]s=0;wire ov;wire signed[15:0]x,y;integer n,seen=0;
 pcm_delay32 d(clk,rst,v,s,ov,x,y);
 always@(posedge clk)begin #1;if(ov)begin
  if(x!==(seen+32)*17||y!==seen*17)$fatal(1,"delay pair %d %d",x,y);seen=seen+1;end end
 initial begin
  repeat(3)@(negedge clk);rst=1;
  for(n=0;n<80;n=n+1)begin @(negedge clk);s=n*17;v=1;@(negedge clk);v=0;repeat(n%3)@(negedge clk);end
  repeat(3)@(negedge clk);if(seen!=48)$fatal(1,"delay valid count");
  $display("ALL DELAY CHECKS PASSED: exactly 32 valid samples, gaps ignored");$finish;
 end
endmodule
