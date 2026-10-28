`timescale 1ns/1ps
module hcsr04_test_top #(
    parameter integer CLK_HZ=50000000, PERIOD_US=100000,TIMEOUT_US=40000,
    QUIET_US=200, SLEW_US=5000,
    BAUD=115200, REPORT_CYCLES=5000000
)(input wire sys_clk,echo_in,output wire trig_out,uart_tx_out,rgb_out);
    reg [10:0] por=0;
    wire rst_n=por[10];
    always @(posedge sys_clk)if(!rst_n)por<=por+1'b1;
    wire measurement_done,echo_level,sample_done,valid;
    wire [2:0] measured_status,status;
    wire [15:0] measured_us,echo_us,distance_mm,filtered_mm,samples,bad_samples;
    wire [6:0] target,control;
    hcsr04_driver #(.CLK_HZ(CLK_HZ),.PERIOD_US(PERIOD_US),.TIMEOUT_US(TIMEOUT_US),.QUIET_US(QUIET_US)) driver(
        .clk(sys_clk),.rst_n(rst_n),.echo_async(echo_in),.trig(trig_out),
        .sample_done(measurement_done),.echo_us(measured_us),.status(measured_status),.echo_level(echo_level));
    distance_process #(.CLK_HZ(CLK_HZ),.SLEW_US(SLEW_US)) process(
        .clk(sys_clk),.rst_n(rst_n),.measurement_done(measurement_done),
        .measured_us(measured_us),.measured_status(measured_status),
        .sample_done(sample_done),.valid(valid),.status(status),.echo_us(echo_us),
        .distance_mm(distance_mm),.filtered_mm(filtered_mm),.target(target),.control(control),
        .samples(samples),.bad_samples(bad_samples));
    distance_report #(.CLK_HZ(CLK_HZ),.BAUD(BAUD),.REPORT_CYCLES(REPORT_CYCLES)) report(
        .clk(sys_clk),.rst_n(rst_n),.valid(valid),.status(status),.echo_us(echo_us),
        .distance_mm(distance_mm),.filtered_mm(filtered_mm),.target(target),.control(control),
        .samples(samples),.bad_samples(bad_samples),.tx(uart_tx_out));
    integer heartbeat;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n)heartbeat<=0;
        else if(heartbeat==CLK_HZ-1)heartbeat<=0;else heartbeat<=heartbeat+1;
    wire [23:0] color=valid ? {8'd4+{4'b0,control[6:3]},16'h0000} :
        status==5 ? 24'h000008 : heartbeat<CLK_HZ/2 ? 24'h000800 : 24'h000000;
    // WS2812 timing is for the physical 50 MHz board clock, not simulation's scaled clock.
    status_rgb rgb(.clk(sys_clk),.rst_n(rst_n),.grb(color),.pin(rgb_out));
endmodule
