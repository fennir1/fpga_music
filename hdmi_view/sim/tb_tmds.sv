`timescale 1ns/1ps
module tb_tmds;
    reg clk=0,reset=1,den=0;reg [7:0] data=0;reg [1:0] ctrl=0;
    wire [9:0] tmds;
    dvi_tx_tmds_enc dut(.clock(clk),.*);
    always #5 clk=~clk;
    integer fd,r,i,di,ci,eni,expected,previous;
    initial begin
        fd=$fopen("build/sim/tmds_vectors.txt","r");if(!fd)$fatal(1,"vectors");
        repeat(3)@(negedge clk);reset=0;i=0;previous=0;
        while(!$feof(fd))begin
            r=$fscanf(fd,"%d %d %d %d\n",eni,di,ci,expected);
            if(r==4)begin
                den=eni;data=di;ctrl=ci;
                @(posedge clk);#1;
                if(i>0&&tmds!==previous[9:0])$fatal(1,"TMDS vector %d actual %h expected %h",i-1,tmds,previous);
                previous=expected;i=i+1;@(negedge clk);
            end
        end
        den=0;data=0;ctrl=0;@(posedge clk);#1;
        if(tmds!==previous[9:0])$fatal(1,"last vector");
        $display("ALL TMDS CHECKS PASSED: %0d independent golden vectors",i);$finish;
    end
endmodule
