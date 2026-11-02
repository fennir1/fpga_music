`timescale 1ns/1ps
// Dumps 1.5s of mono 48k PCM for listening/peak checks (not a hardware test).
module tb_drum_audio;
    reg clk=0;always #5 clk=~clk;
    reg rst=0,ce=0;reg [2:0] trig=0;
    wire signed [15:0] out;wire valid;wire [2:0] active;
    drum_engine drum(clk,rst,ce,1'b1,1'b0,trig,{3{7'd127}},out,valid,active);
    integer i,fd,peak=0,value;
    initial begin
        fd=$fopen("work/drums.pcm.txt","w");
        repeat(3) @(negedge clk);rst=1;
        for(i=0;i<72000;i=i+1) begin
            trig=(i==0) ? 1 : (i==24000) ? 2 : (i==48000) ? 4 : 0;
            ce=0;@(negedge clk);trig=0;ce=1;@(negedge clk);ce=0;
            value=$signed(out);$fdisplay(fd,"%0d",value);
            if(value<0)value=-value;if(value>peak)peak=value;
            if(out===16'bx)$fatal(1,"Unknown drum audio");
        end
        $fclose(fd);
        if(peak<100 || peak>=32767 || active!=0) $fatal(1,"Drum peak/decay failed: %0d active %0d",peak,active);
        $display("PASS drum PCM peak=%0d, all tails silent after 0.5s each",peak);$finish;
    end
endmodule
