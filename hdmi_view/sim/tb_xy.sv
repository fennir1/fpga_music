`timescale 1ns/1ps
module tb_xy;
 reg clk=0;always #5 clk=~clk;
 reg rst=0,valid=0,ack=0;reg signed[15:0]x=0,y=0;
 wire req,bank,hb,we,wd;wire[14:0]addr;
 xy_trace_capture #(.POINTS(4)) d(clk,rst,valid,x,y,ack,req,bank,hb,we,addr,wd);
 reg memory[0:32767];integer writes=0,i;
 always@(posedge clk)if(we)begin memory[addr]=wd;writes=writes+1;end
 task point(input integer xx,yy);begin
   wait(d.state==1);@(negedge clk);x=xx;y=yy;valid=1;@(negedge clk);valid=0;
   wait(d.state!=1);wait(d.state!=2);
 end endtask
 initial begin
  repeat(4)@(negedge clk);rst=1;
  wait(d.state==1);repeat(2)@(negedge clk); // Commit the registered final clear write.
  for(i=0;i<16384;i=i+1)if(memory[i]!==0)$fatal(1,"bitmap clear %0d",i);
  point(-32768,-32768);point(32767,32767);point(-32768,32767);point(32767,-32768);
  wait(req);@(negedge clk);if(bank)$fatal(1,"wrong first bank");
  for(i=0;i<128;i=i+1)begin
    if(!memory[(127-i)*128+i]||!memory[i]||!memory[i*128+i])$fatal(1,"Bresenham line hole %0d",i);
  end
  if(memory[64*128+10]!==0)$fatal(1,"spurious point");
  i=writes;repeat(100)@(negedge clk);if(writes!=i)$fatal(1,"writing held mailbox bank");
  ack=req;wait(d.state==0);repeat(20)@(negedge clk);
  if(!addr[14]||!memory[127*128])$fatal(1,"old displayed bank overwritten");
  $display("ALL XY CHECKS PASSED: signed corners, diagonal/horizontal interpolation, cleared banks, mailbox ownership");$finish;
 end
 initial begin #1000000;$fatal(1,"XY timeout %d",d.state);end
endmodule
