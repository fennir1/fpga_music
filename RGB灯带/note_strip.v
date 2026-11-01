`timescale 1ns/1ps
// Same 50MHz clock as the musical key-state producer. No PCM input required.
module note_strip #(parameter integer REFRESH_CYCLES=250000)(
 input wire clk,rst_n,guide_mode,
 input wire [11:0] live_keys,guide_keys,
 input wire [23:0] status_grb,
 output wire pin
);
 reg [31:0] refresh;
 reg [383:0] colors;
 wire ready;
 wire [11:0] shown=guide_mode ? guide_keys : live_keys;
 integer k;
 always @* begin
  colors=0;colors[383 -: 24]=status_grb;
  for(k=0;k<12;k=k+1)
   if(shown[k])colors[359-k*24 -: 24]=guide_mode ? 24'h000008 : 24'h080000;
  // External pixels 13..15 remain dark. Index 0 is the onboard LED.
 end
 always @(posedge clk or negedge rst_n)
  if(!rst_n)refresh<=0;
  else if(refresh==REFRESH_CYCLES-1)refresh<=0;
  else refresh<=refresh+1'b1;
 ws2812_chain #(.PIXELS(16)) tx(.clk(clk),.rst_n(rst_n),
  .start(ready && refresh==REFRESH_CYCLES-1),.colors(colors),.ready(ready),.pin(pin));
endmodule
