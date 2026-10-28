`timescale 1ns/1ps
module pressure_test_top #(
    parameter integer CLK_HZ=50000000,
    parameter [13:0] LOW_CODE=0,HIGH_CODE=1552,
    parameter integer REVERSE=0
)(input wire sys_clk,adc_p,adc_n,output wire uart_tx_out,rgb_out);
    reg [10:0] por=0;
    wire rst_n=por[10];
    always @(posedge sys_clk)if(!rst_n)por<=por+1'b1;
    wire adc_reset_n,adc_enable,adc_request,adc_ready,sample_valid,data_valid;
    wire [13:0] adc_value,sample_value,raw,filtered,minimum,maximum;
    wire [1:0] error_code;
    wire [15:0] timeout_count,samples,press_count,release_count;
    wire [6:0] pressure;
    wire active,pressed,released,overrange;
    pressure_adc adc(.adc_p(adc_p),.adc_n(adc_n),.reset_n(adc_reset_n),.enable(adc_enable),.request(adc_request),.ready(adc_ready),.value(adc_value));
    pressure_sampler #(.CLK_HZ(CLK_HZ)) sampler(
        .clk(sys_clk),.rst_n(rst_n),.adc_ready_async(adc_ready),.adc_value_async(adc_value),
        .adc_reset_n(adc_reset_n),.adc_enable(adc_enable),.adc_request(adc_request),
        .sample_valid(sample_valid),.data_valid(data_valid),.sample_value(sample_value),
        .error_code(error_code),.timeout_count(timeout_count));
    pressure_process #(.LOW_CODE(LOW_CODE),.HIGH_CODE(HIGH_CODE),.REVERSE(REVERSE)) process(
        .clk(sys_clk),.rst_n(rst_n),.sample_valid(sample_valid),.data_valid(data_valid),.sample_value(sample_value),
        .raw(raw),.filtered(filtered),.minimum(minimum),.maximum(maximum),.pressure(pressure),
        .active(active),.pressed(pressed),.released(released),.overrange(overrange),
        .samples(samples),.press_count(press_count),.release_count(release_count));
    pressure_report #(.CLK_HZ(CLK_HZ)) report(
        .clk(sys_clk),.rst_n(rst_n),.data_valid(data_valid),.active(active),.overrange(overrange),
        .error_code(error_code),.raw(raw),.filtered(filtered),.minimum(minimum),.maximum(maximum),
        .pressure(pressure),.samples(samples),.timeout_count(timeout_count),
        .press_count(press_count),.release_count(release_count),.tx(uart_tx_out));
    reg [31:0] heartbeat;
    always @(posedge sys_clk or negedge rst_n)
        if(!rst_n)heartbeat<=0;
        else if(heartbeat==CLK_HZ-1)heartbeat<=0;else heartbeat<=heartbeat+1'b1;
    wire [7:0] red_level={4'b0000,pressure[6:3]};
    wire [7:0] green_level=8'd15-red_level;
    wire [23:0] color=error_code!=0||overrange ? 24'h000800 : !data_valid ? 24'h000008 :
        active ? {green_level,red_level,8'd0} : heartbeat<CLK_HZ/2 ? 24'h080000 : 24'h000000;
    status_rgb rgb(.clk(sys_clk),.rst_n(rst_n),.grb(color),.pin(rgb_out));
endmodule
