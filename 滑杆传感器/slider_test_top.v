`timescale 1ns/1ps
module slider_test_top #(
    parameter integer CLK_HZ=50000000,
    parameter [13:0] LOW_CODE=0,HIGH_CODE=1572,
    parameter integer REVERSE=0
)(input wire sys_clk,adc_p,adc_n,output wire uart_tx_out,rgb_out);
    reg [10:0] por=0;
    wire rst_n=por[10];
    always @(posedge sys_clk)if(!rst_n)por<=por+1'b1;
    wire adc_reset_n,adc_enable,adc_request,adc_ready,valid,updated,changed,overrange;
    wire [13:0] adc_value,raw,filtered,minimum,maximum;
    wire [6:0] position,control_value;
    wire control_strobe,control_valid;
    wire [1:0] error_code;
    wire [15:0] samples,timeout_count;
    slider_adc adc(.adc_p(adc_p),.adc_n(adc_n),.reset_n(adc_reset_n),.enable(adc_enable),.request(adc_request),.ready(adc_ready),.value(adc_value));
    slider_driver #(.CLK_HZ(CLK_HZ),.LOW_CODE(LOW_CODE),.HIGH_CODE(HIGH_CODE),.REVERSE(REVERSE)) driver(
        .clk(sys_clk),.rst_n(rst_n),.adc_ready_async(adc_ready),.adc_value_async(adc_value),
        .adc_reset_n(adc_reset_n),.adc_enable(adc_enable),.adc_request(adc_request),
        .raw(raw),.filtered(filtered),.minimum(minimum),.maximum(maximum),.position(position),
        .valid(valid),.updated(updated),.changed(changed),.overrange(overrange),
        .error_code(error_code),.samples(samples),.timeout_count(timeout_count),
        .control_strobe(control_strobe),.control_value(control_value),.control_valid(control_valid));
    slider_report #(.CLK_HZ(CLK_HZ)) report(
        .clk(sys_clk),.rst_n(rst_n),.valid(valid),.overrange(overrange),.error_code(error_code),
        .raw(raw),.filtered(filtered),.minimum(minimum),.maximum(maximum),.position(position),
        .samples(samples),.timeout_count(timeout_count),.tx(uart_tx_out));
    wire [7:0] red_level={4'b0000,position[6:3]};
    wire [7:0] green_level=8'd15-red_level;
    wire [23:0] color=error_code!=0||overrange ? 24'h000800 : !valid ? 24'h000008 : {green_level,red_level,8'd0};
    status_rgb rgb(.clk(sys_clk),.rst_n(rst_n),.grb(color),.pin(rgb_out));
endmodule
