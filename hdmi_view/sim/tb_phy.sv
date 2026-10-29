`timescale 1ns/1ps
module tb_phy;
    reg pixel_clock=0,ddr_bit_clock=0,reset=1;
    reg [9:0] data=10'b1101000101;
    wire [1:0] tmds_lane;
    GSR GSR(.GSRI(1'b1));
    dvi_tx_tmds_phy dut(.*);
    always #10 pixel_clock=~pixel_clock;
    always #2 ddr_bit_clock=~ddr_bit_clock;
    reg [79:0] captured;
    integer i,k,matched,ok;
    initial begin
        #1;reset=0;#1;reset=1;#9;reset=0;
        for(i=0;i<4;i=i+1)begin
            @(negedge ddr_bit_clock);#0.1;
            if(dut.reset_pipe[3] !== (i<3))$fatal(1,"serial-domain reset release %d",i);
        end
        repeat(20)@(posedge pixel_clock);
        for(i=0;i<80;i=i+1)begin
            @(ddr_bit_clock);#0.1;
            if(tmds_lane[1]!==~tmds_lane[0])$fatal(1,"differential complement");
            captured[i]=tmds_lane[1];
        end
        matched=0;
        for(k=0;k<10;k=k+1)begin
            ok=1;for(i=0;i<80;i=i+1)if(captured[i]!==data[(i+k)%10])ok=0;
            if(ok)matched=1;
        end
        if(!matched)$fatal(1,"native OSER10 bit ordering %h",captured);
        #0.3;reset=1;#0.1;
        if(dut.reset_pipe!==4'b1111)$fatal(1,"asynchronous reset assertion");
        $display("ALL PHY CHECKS PASSED: native OSER10/ELVDS, DDR bit order, differential output, reset domain");$finish;
    end
    initial begin #5000;$fatal(1,"PHY timeout");end
endmodule
