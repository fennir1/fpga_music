`timescale 1ns/1ps
module tb_report;
    reg clk=0,rst_n=0,locked=1,frames_alive=1;reg [15:0] frames=16'h1a2f;
    wire tx;always #5 clk=~clk;
    // 10 clocks per 115200 baud bit, actual serial waveform decoded below.
    hdmi_report #(.CLK_HZ(1152000))dut(.*);
    reg [7:0] b;integer i,j;
    reg [8*35-1:0] expected={"HDM03 1024x600 P51250 L1 A1 F1A2F",8'd13,8'd10};
    initial begin #21;rst_n=1;
        for(j=0;j<35;j=j+1)begin
            @(negedge tx);repeat(15)@(posedge clk);#1;
            for(i=0;i<8;i=i+1)begin b[i]=tx;repeat(10)@(posedge clk);#1;end
            if(tx!==1)$fatal(1,"stop bit");
            if(b!==(expected>>((34-j)*8)&255))$fatal(1,"UART byte %d actual %h",j,b);
            // Changing live state during a line must not tear its snapshot.
            if(j==5)begin locked=0;frames_alive=0;frames=0;end
        end
        $display("ALL UART CHECKS PASSED: waveform, identifier, fixed mode, atomic snapshot");$finish;
    end
    initial begin #20000000;$fatal(1,"UART timeout");end
endmodule
