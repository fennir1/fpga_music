`timescale 1ns/1ps
module tb_adc_priority;
 reg clk=0;always #10 clk=~clk;
 reg rst_n=0;
 reg [11:0] key_on=0,requests=0;
 reg [3:0] cursor=0;
 adc15_scan dut(.clk(clk),.rst_n(rst_n),.key_on(key_on),.adc_ready_async(1'b0),.adc_value_async(14'd0),.sample_ready(1'b1));
 integer mask,pos,offset,expected,candidate;
 initial begin
  force dut.pending=requests;force dut.priority_cursor=cursor;
  for(pos=0;pos<12;pos=pos+1)begin
   cursor=pos;
   for(mask=0;mask<4096;mask=mask+1)begin
    requests=mask;#1;expected=-1;
    for(offset=11;offset>=0;offset=offset-1)begin
     candidate=(pos+offset)%12;
     if(requests[candidate])expected=candidate;
    end
    if(dut.priority_found !== (mask!=0))$fatal(1,"found");
    if(expected>=0 && dut.priority_choice!=expected)$fatal(1,"round-robin mask=%h cursor=%0d expected=%0d actual=%0d",mask,pos,expected,dut.priority_choice);
   end
  end
  requests=0;cursor=10;key_on=12'h004;#1;
  if(!dut.priority_found || dut.priority_choice!=2)$fatal(1,"fresh key event");
  $display("ALL PASS: ADC priority equivalence, all 4096 masks x 12 cursors and fresh event");$finish;
 end
endmodule
