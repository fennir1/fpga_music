`timescale 1ns/1ps
module tb_capture;
 reg clk=0;always #5 clk=~clk;
 reg rst=0,valid=0,clip=0,ack=0;reg signed[15:0] sample=0;
 wire req,bank,we,hb;wire[18:0]stats;wire[9:0]addr;wire[31:0]data;
 audio_scope_capture #(.SAMPLE_RATE_HZ(32),.COLUMNS(4),.BIN_SAMPLES(4),.AUTO_SAMPLES(8),.METER_SAMPLES(4))
 d(clk,rst,valid,sample,clip,ack,req,bank,stats,we,addr,data,hb);
 reg[31:0] memory[0:1023];integer writes=0,i;reg [31:0]golden[0:3];
 always@(posedge clk)if(we)begin memory[addr]=data;writes=writes+1;end
 task push(input integer v,input bit c);begin
   @(negedge clk);sample=v;clip=c;valid=1;@(negedge clk);valid=0;
   repeat(2)@(negedge clk); // Arbitrary gaps must not advance binning/meters.
 end endtask
 initial begin
   repeat(3)@(negedge clk);rst=1;push(-20,0);push(-10,0);push(3,0);push(7,0);push(-2,0);push(4,0);
   push(-32768,1);push(32767,0);push(0,0);push(17,0);
   push(1000,0);push(-1000,0);push(0,0);push(44,0);
   push(-8,0);push(2,0);push(-4,0);push(9,0);
   repeat(3)@(negedge clk);
   golden[0]={16'd7,16'hfffe};golden[1]={16'h7fff,16'h8000};
   golden[2]={16'd1000,16'hfc18};golden[3]={16'd44,16'hfff8};
   if(!req||bank||writes!=4)$fatal(1,"publication/write count");
   for(i=0;i<4;i=i+1)if(memory[i]!==golden[i])$fatal(1,"minmax column %0d: %h",i,memory[i]);
   if(stats[18:16]!=3'b111||stats[15:0]<30000)$fatal(1,"clip/rail/trigger/abs(-32768) %h",stats);
   for(i=0;i<40;i=i+1)push(0,0);
   if(writes!=4||!req||!stats[18])$fatal(1,"mailbox changed before ack");
   ack=req;repeat(5)@(negedge clk);
   for(i=0;i<24;i=i+1)push(0,0);
   repeat(3)@(negedge clk);
   if(req||!bank||writes!=8||stats[18:16]!=0)$fatal(1,"auto silence/next bank %h",stats);
   for(i=512;i<516;i=i+1)if(memory[i]!==0)$fatal(1,"silence minmax");
   // Reset one-sided operation is forbidden by contract; coordinated reset is exercised here.
   rst=0;repeat(3)@(negedge clk);rst=1;ack=0;push(2000,0);
   for(i=0;i<19;i=i+1)push(2000,0);
   if(d.peak_hold!=2000)$fatal(1,"steady level must not decay");
   $display("ALL CAPTURE CHECKS PASSED");$finish;
 end
 initial begin #100000;$fatal(1,"timeout");end
endmodule
