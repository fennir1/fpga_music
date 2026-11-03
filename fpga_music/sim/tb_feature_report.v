`timescale 1ns/1ps
module tb_feature_report;
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,request=0,ready=0;reg [1:0] kind=2;
 reg [15:0] left_ticks=65535,hits=255,wrong=65535,missed=255;
 wire valid,busy;wire[7:0] data;
 feature_report dut(.clk(clk),.rst_n(rst_n),.request(request),.kind(kind),.error(4'd2),
  .running(1'b1),.finished(1'b1),.index(8'd254),.count(8'd255),.target(7'd127),.preview(7'd60),.preview_valid(1'b0),
  .left_ticks(left_ticks),.hits(hits),.wrong(wrong),.missed(missed),.fault(3'd3),.tx_ready(ready),.tx_valid(valid),.tx_data(data),.busy(busy));
 reg[511:0] line=0;integer lines=0;reg[1:0] phase=0;
 reg stalled=0;reg[7:0] last;
 always @(posedge clk) if(rst_n)begin
  if(stalled && (!valid || data!==last))$fatal(1,"byte changed while stalled");
  stalled<=valid && !ready;last<=data;
  if(valid && ready)begin
   if(data==10)begin
    if(lines==0 && line!="XGS,1,1,254,127,128,65535,255,65535,255,3,255")$fatal(1,"snapshot %0s",line);
    if(lines==1 && line!="XERR,2")$fatal(1,"error %0s",line);
    if(lines==2 && line!="XOK")$fatal(1,"ok %0s",line);
    line<=0;lines<=lines+1;
   end else line<={line[503:0],data};
  end
 end
 always @(negedge clk)begin phase<=phase+1'b1;ready<=(phase==0 || phase==3);end
 task start;input[1:0] k;begin @(negedge clk);kind=k;request=1;@(negedge clk);request=0;end endtask
 initial begin
  repeat(4)@(negedge clk);rst_n=1;start(2);
  // Changing source state while transmitting must not change the captured reply.
  left_ticks=0;hits=0;wrong=0;missed=0;
  wait(!busy);start(1);wait(!busy);start(0);wait(!busy);repeat(2)@(negedge clk);
  if(lines!=3)$fatal(1,"missing replies");$display("ALL PASS: feature formatter boundaries, captured fields and stalled bytes");$finish;
 end
 initial begin #1000000;$fatal(1,"timeout");end
endmodule
