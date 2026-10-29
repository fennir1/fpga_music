`timescale 1ns/1ps
module tb_fft;
 reg clk=0;always #5 clk=~clk;
 reg rst=0,valid=0,ack=0;reg signed[15:0]sample=0;wire req;wire[255:0]bars;
 fft_spectrum d(clk,rst,valid,sample,ack,req,bars);
 integer f,o,n,i,j,v,ret,frames;reg last;reg[255:0]held;
 initial begin
  f=$fopen("build/sim/fft_inputs.txt","r");o=$fopen("build/sim/fft_output.txt","w");
  ret=$fscanf(f,"%d\n",frames);repeat(4)@(negedge clk);rst=1;
  for(n=0;n<frames;n=n+1)begin
   last=req;
   for(i=0;i<1024;i=i+1)begin
    ret=$fscanf(f,"%d\n",v);@(negedge clk);valid=1;sample=v;@(negedge clk);valid=0;
   end
   wait(req!=last);@(negedge clk);held=bars;$fdisplay(o,"CASE %0d %064h",n,bars);
   for(i=0;i<1024;i=i+1)$fdisplay(o,"%0d %0d",$signed(d.storage.words[i][35:18]),$signed(d.storage.words[i][17:0]));
   repeat(10)begin @(negedge clk);valid=1;sample=32767;end
   @(negedge clk);valid=0;if(bars!==held||req==last)$fatal(1,"FFT mailbox not held");
   ack=req;repeat(6)@(negedge clk);
  end
  $fclose(o);$fclose(f);$display("ALL FFT RTL CHECKS PASSED: %0d complete FFTs, held mailbox",frames);$finish;
 end
 initial begin #10000000;$fatal(1,"FFT timeout state=%0d count=%0d",d.state,d.count);end
endmodule
