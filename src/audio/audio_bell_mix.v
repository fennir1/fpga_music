`timescale 1ns/1ps
// Register both the 17-bit sum and the saturated result. sample_valid travels
// with the data; downstream must use this valid instead of vibrato_valid.
module audio_bell_mix (
    input wire clk,rst_n,
    input wire signed [15:0] main_sample,bell_sample,
    input wire main_valid,
    output reg signed [15:0] sample_out,
    output reg sample_valid
);
    reg signed [16:0] sum_reg;
    reg sum_valid;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            sum_reg<=0;sum_valid<=0;sample_out<=0;sample_valid<=0;
        end else begin
            sum_valid<=main_valid;
            if(main_valid)
                sum_reg<=$signed({main_sample[15],main_sample})+
                         $signed({bell_sample[15],bell_sample});
            sample_valid<=sum_valid;
            if(sum_valid) begin
                if(sum_reg>17'sd32767) sample_out<=16'sh7fff;
                else if(sum_reg < -17'sd32768) sample_out<=16'sh8000;
                else sample_out<=sum_reg[15:0];
            end
        end
    end
endmodule
