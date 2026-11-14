`timescale 1ns/1ps
// Capture samples + volume, multiply L/R in parallel, then extract output.
// Exactly the original floor(sample * volume / 128), with 2 extra cycles.
// Supports one input pair per clock and bubbles; all valid bits are pipelined.
module audio_gain_stereo (
    input wire clk,rst_n,
    input wire signed [15:0] sample_in_l,sample_in_r,
    input wire sample_in_valid,
    input wire [6:0] master_volume,
    output reg signed [15:0] sample_out_l,sample_out_r,
    output reg sample_out_valid
);
    reg signed [15:0] input_l,input_r;
    reg signed [7:0] volume_reg;
    reg signed [23:0] product_l,product_r;
    reg input_valid,product_valid;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            input_l<=0;input_r<=0;volume_reg<=0;
            product_l<=0;product_r<=0;input_valid<=0;product_valid<=0;
            sample_out_l<=0;sample_out_r<=0;sample_out_valid<=0;
        end else begin
            input_valid<=sample_in_valid;
            if(sample_in_valid) begin
                input_l<=sample_in_l;input_r<=sample_in_r;
                volume_reg<=$signed({1'b0,master_volume});
            end
            product_valid<=input_valid;
            if(input_valid) begin
                product_l<=input_l*volume_reg;
                product_r<=input_r*volume_reg;
            end
            sample_out_valid<=product_valid;
            if(product_valid) begin
                sample_out_l<=product_l[22:7];
                sample_out_r<=product_r[22:7];
            end
        end
    end
endmodule
