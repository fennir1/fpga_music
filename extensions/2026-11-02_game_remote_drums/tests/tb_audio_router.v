`timescale 1ns/1ps
module tb_audio_router;
    reg clk=0;always #5 clk=~clk;
    reg rst=0,select=0,original_valid=0;
    reg [11:0] og=0,oo=0;
    reg [83:0] onotes=0,ov=0;
    reg [7:0] rg=0,ron=0,roff=0;
    reg [55:0] rn=0,rv=0;
    wire ev,overflow;wire [11:0] g,o;wire [83:0] n,v;
    performance_router router(clk,rst,select,original_valid,og,oo,onotes,ov,rg,ron,roff,rn,rv,ev,g,o,n,v,overflow);
    reg dm=0,mv=0,dv=0;reg signed [15:0] ms=0,ds=0;
    wire signed [15:0] out;wire valid;
    feature_audio_mix mix(dm,ms,ds,mv,dv,out,valid);
    task cycles;input integer count;integer k;begin for(k=0;k<count;k=k+1) @(negedge clk);end endtask
    integer i;reg saw_release;
    initial begin
        cycles(3);rst=1;cycles(2);
        for(i=-32768;i<32768;i=i+257) begin
            ms=i;ds=-i;mv=i[0];dv=~mv;#1;
            if(out!==ms || valid!==mv) $fatal(1,"Old audio bypass changed");
        end
        dm=1;ds=-12000;dv=1;#1;if(out!=-12000 || !valid) $fatal(1,"Drum audio selection failed");
        cycles(1);original_valid=1;og=1;oo=1;onotes[6:0]=60;cycles(1);original_valid=0;oo=0;
        if(!ev || g!=1 || o!=1) $fatal(1,"Original events changed");
        select=1;cycles(1);if(!ev || g!=0) $fatal(1,"Mode switch did not release");
        rg=3;ron=3;rn[6:0]=60;rn[13:7]=72;cycles(1);ron=0;cycles(1026);
        if(g!=3 || n[6:0]!=60 || n[13:7]!=72) $fatal(1,"Remote slots not routed");
        rg=0;roff=3;cycles(1);roff=0;cycles(1026);if(g!=0) $fatal(1,"Remote release lost");
        select=0;cycles(1028);if(g!=1) $fatal(1,"Original held key not restored");
        $display("PASS audio bypass and exclusive remote router");$finish;
    end
endmodule
