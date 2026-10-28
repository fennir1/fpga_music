`timescale 1ns/1ps
// Synchronize ready; capture its held data only after observing low then high.
module pressure_sampler #(
    parameter integer CLK_HZ=50000000,
    parameter integer RESET_CYCLES=CLK_HZ/50000,
    parameter integer SETTLE_CYCLES=CLK_HZ/50000,
    parameter integer REQUEST_CYCLES=CLK_HZ/1000000,
    parameter integer TIMEOUT_CYCLES=CLK_HZ/500,
    parameter integer GAP_CYCLES=CLK_HZ/1000
)(
    input wire clk, rst_n, adc_ready_async,
    input wire [13:0] adc_value_async,
    output reg adc_reset_n, adc_enable, adc_request,
    output reg sample_valid, data_valid,
    output reg [13:0] sample_value,
    output reg [1:0] error_code,
    output reg [15:0] timeout_count
);
    localparam RESET=0,SETTLE=1,REQUEST=2,WAIT_LOW=3,WAIT_HIGH=4,CAPTURE=5,GAP=6;
    reg [2:0] state;
    reg [1:0] ready_sync;
    reg [31:0] count;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) ready_sync<=0;
        else ready_sync<={ready_sync[0],adc_ready_async};
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state<=RESET; count<=0; adc_reset_n<=0; adc_enable<=0; adc_request<=0;
            sample_valid<=0; data_valid<=0; sample_value<=0; error_code<=0; timeout_count<=0;
        end else begin
            sample_valid<=0;
            case(state)
                RESET: begin
                    adc_reset_n<=0; adc_enable<=0; adc_request<=0;
                    if(count==RESET_CYCLES-1) begin
                        count<=0; adc_reset_n<=1; adc_enable<=1; state<=SETTLE;
                    end else count<=count+1'b1;
                end
                SETTLE: if(count==SETTLE_CYCLES-1) begin
                    count<=0; adc_request<=1; state<=REQUEST;
                end else count<=count+1'b1;
                REQUEST: if(count==REQUEST_CYCLES-1) begin
                    count<=0; adc_request<=0; state<=WAIT_LOW;
                end else count<=count+1'b1;
                WAIT_LOW,WAIT_HIGH: begin
                    if(state==WAIT_LOW && !ready_sync[1]) begin count<=0; state<=WAIT_HIGH; end
                    else if(state==WAIT_HIGH && ready_sync[1]) begin count<=0; state<=CAPTURE; end
                    else if(count==TIMEOUT_CYCLES-1) begin
                        error_code <= state==WAIT_LOW ? 2'd1 : 2'd2;
                        data_valid<=0; timeout_count<=timeout_count+1'b1;
                        count<=0; state<=RESET; adc_reset_n<=0; adc_enable<=0;
                    end else count<=count+1'b1;
                end
                CAPTURE: begin
                    sample_value<=adc_value_async; sample_valid<=1; data_valid<=1; error_code<=0;
                    adc_reset_n<=0; adc_enable<=0; count<=0; state<=GAP;
                end
                GAP: if(count==GAP_CYCLES-1) begin count<=0; state<=RESET; end
                     else count<=count+1'b1;
                default: begin state<=RESET; count<=0; end
            endcase
        end
    end
endmodule
