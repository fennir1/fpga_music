`timescale 1ns/1ps
module tb_link;
 reg clk=0;always #7 clk=~clk;
 reg rst=0,fe=0,req=0,bank=0,hb=0;reg[18:0]stats=0;
 wire ack,rb,tv,alive;wire[18:0]ds;
 audio_scope_link #(.STALE_CYCLES(20)) d(clk,rst,fe,req,bank,hb,stats,ack,rb,tv,ds,alive);
 initial begin
  repeat(3)@(negedge clk);rst=1;req=1;stats=19'h71234;hb=1;
  repeat(6)@(negedge clk);
  if(ack||!rb||tv||!alive)$fatal(1,"accepted away from frame boundary");
  fe=1;@(negedge clk);fe=0;
  if(!ack||rb||!tv||ds!==19'h71234)$fatal(1,"coherent publication");
  repeat(25)@(negedge clk);if(alive)$fatal(1,"stale detection");
  hb=0;repeat(5)@(negedge clk);if(!alive)$fatal(1,"fresh detection");
  req=0;bank=1;stats=19'h14567;repeat(5)@(negedge clk);
  if(rb||ds!==19'h71234)$fatal(1,"torn mailbox");
  fe=1;@(negedge clk);fe=0;if(ack||!rb||ds!==19'h14567)$fatal(1,"second bank");
  $display("ALL LINK CHECKS PASSED");$finish;
 end
endmodule
