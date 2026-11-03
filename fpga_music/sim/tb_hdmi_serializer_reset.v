`timescale 1ns/1ps
module tb_hdmi_serializer_reset;
    reg pixel=0,serial=0,reset=0;
    always #9.755 pixel=~pixel;
    always #1.951 serial=~serial;
    wire [1:0] lane;
    dvi_tx_tmds_phy dut(pixel,serial,reset,10'b1010011100,lane);
    integer trial,edge_count;
    initial begin
        for(trial=0;trial<9;trial=trial+1)begin
            #(0.173+trial*0.211);reset=1;#0.001;
            if(dut.reset_pipe!==4'b1111 || lane[1]!==1)$fatal(1,"reset did not assert asynchronously");
            #(0.731+trial*0.139);reset=0;
            for(edge_count=1;edge_count<=4;edge_count=edge_count+1)begin
                @(negedge serial);#0.001;
                if(lane[1] !== (edge_count<4))$fatal(1,"release must take four SERIAL falling edges, trial %0d edge %0d",trial,edge_count);
            end
            repeat(5)begin @(negedge serial);#0.001;if(lane[1]!==0)$fatal(1,"spurious reset");end
        end
        $display("ALL PASS: serializer asynchronous reset assertion and four falling-fast-clock release edges across nine phases");
        $finish;
    end
    initial begin #10000;$fatal(1,"timeout");end
endmodule
// Observe the RESET pin passed to the actual primitive. Primitive timing itself
// is checked by Gowin P&R; these stubs only expose the reset release behavior.
module OSER10(input D0,D1,D2,D3,D4,D5,D6,D7,D8,D9,PCLK,FCLK,RESET,output Q);
    assign Q=RESET;
endmodule
module ELVDS_OBUF(input I,output O,OB);assign O=I;assign OB=~I;endmodule
