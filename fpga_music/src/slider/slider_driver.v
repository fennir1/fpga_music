`timescale 1ns/1ps
// Reusable 50MHz fabric interface. No UART or musical meaning in the driver.
module slider_driver #(
    parameter integer CLK_HZ=50000000, CONTROL_CYCLES=CLK_HZ/200,
    parameter [13:0] LOW_CODE=0,HIGH_CODE=1572,
    parameter integer REVERSE=0
)(
    input wire clk,rst_n,adc_ready_async,
    input wire [13:0] adc_value_async,
    output wire adc_reset_n,adc_enable,adc_request,
    output wire [13:0] raw,filtered,minimum,maximum,
    output wire [6:0] position,
    output wire valid,updated,changed,overrange,
    output wire [1:0] error_code,
    output wire [15:0] samples,timeout_count,
    output reg control_strobe,
    output reg [6:0] control_value,
    output reg control_valid
);
    wire sample_valid,data_valid,process_valid;
    wire [13:0] sample_value;
    slider_sampler #(.CLK_HZ(CLK_HZ)) sampler(
        .clk(clk),.rst_n(rst_n),.adc_ready_async(adc_ready_async),.adc_value_async(adc_value_async),
        .adc_reset_n(adc_reset_n),.adc_enable(adc_enable),.adc_request(adc_request),
        .sample_valid(sample_valid),.data_valid(data_valid),.sample_value(sample_value),
        .error_code(error_code),.timeout_count(timeout_count));
    slider_process #(.LOW_CODE(LOW_CODE),.HIGH_CODE(HIGH_CODE),.REVERSE(REVERSE)) process(
        .clk(clk),.rst_n(rst_n),.sample_valid(sample_valid),.data_valid(data_valid),.sample_value(sample_value),
        .raw(raw),.filtered(filtered),.minimum(minimum),.maximum(maximum),.position(position),
        .value_valid(process_valid),.updated(updated),.changed(changed),.overrange(overrange),.samples(samples));
    assign valid=data_valid && process_valid && !overrange;
    reg [31:0] timer;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n)begin timer<=0;control_strobe<=0;control_value<=0;control_valid<=0;end
        else begin
            control_strobe<=0;
            if(!valid)control_valid<=0;
            if(timer==CONTROL_CYCLES-1)begin
                timer<=0;control_strobe<=1;control_value<=valid ? position : 7'd0;control_valid<=valid;
            end else timer<=timer+1'b1;
        end
    end
endmodule
