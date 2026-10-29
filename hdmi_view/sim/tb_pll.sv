`timescale 1ns/1ps
module tb_pll;
    reg clkin=0;always #10 clkin=~clkin;
    wire lock,clkout0,clkout1;hdmi_pll dut(.*);
    realtime a,b,period0,period1;
    initial begin
        wait(lock);repeat(20)@(posedge clkout0);
        a=$realtime;repeat(100)@(posedge clkout0);b=$realtime;period0=(b-a)/100;
        a=$realtime;repeat(100)@(posedge clkout1);b=$realtime;period1=(b-a)/100;
        if(period0<19.50||period0>19.53||period1<3.89||period1>3.92)$fatal(1,"PLL periods %f %f",period0,period1);
        if(period0/period1<4.99||period0/period1>5.01)$fatal(1,"PLL ratio");
        $display("ALL PLL CHECKS PASSED: native Gowin model pixel=%fns serial=%fns",period0,period1);$finish;
    end
    initial begin #2000000;$fatal(1,"PLL timeout");end
endmodule
