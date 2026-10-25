`timescale 1ns/1ps
// Voltage-mode ADCVALUE is UNSIGNED (UG299). Never reinterpret bit13 as sign.
module slider_process #(
    parameter [13:0] LOW_CODE=14'd0, HIGH_CODE=14'd1572,
    parameter integer REVERSE=0
)(
    input wire clk,rst_n,sample_valid,data_valid,
    input wire [13:0] sample_value,
    output reg [13:0] raw,filtered,minimum,maximum,
    output reg [6:0] position,
    output reg value_valid,updated,changed,overrange,
    output reg [15:0] samples
);
    reg seen,map_pending,divide_pending,commit_pending;
    reg [14:0] accumulator;
    wire [14:0] next_acc=seen ? accumulator-{1'b0,accumulator[14:1]}+{1'b0,sample_value} : {sample_value,1'b0};
    localparam [13:0] SPAN=HIGH_CODE>LOW_CODE ? HIGH_CODE-LOW_CODE : 14'd1;
    reg [20:0] product;
    reg [1:0] endpoint;
    reg [6:0] normalized;
    wire [20:0] quotient=product/SPAN;
    wire [6:0] mapped=REVERSE ? 7'd127-normalized : normalized;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            seen<=0;map_pending<=0;divide_pending<=0;commit_pending<=0;accumulator<=0;
            product<=0;endpoint<=0;normalized<=0;
            raw<=0;filtered<=0;minimum<=14'h3fff;maximum<=0;position<=0;
            value_valid<=0;updated<=0;changed<=0;overrange<=0;samples<=0;
        end else begin
            updated<=0;changed<=0;map_pending<=0;
            divide_pending<=map_pending && data_valid;
            commit_pending<=divide_pending && data_valid;
            if(!data_valid) begin
                seen<=0;accumulator<=0;value_valid<=0;position<=0;
                divide_pending<=0;commit_pending<=0;
            end else if(sample_valid) begin
                raw<=sample_value;samples<=samples+1'b1;
                if(sample_value<minimum)minimum<=sample_value;
                if(sample_value>maximum)maximum<=sample_value;
                overrange<=sample_value>=14'd2048;
                if(sample_value>=14'd2048 || HIGH_CODE<=LOW_CODE || HIGH_CODE>=2048) begin
                    seen<=0;accumulator<=0;value_valid<=0;position<=0;
                end else begin
                    accumulator<=next_acc;filtered<=next_acc[14:1];
                    seen<=1;map_pending<=1;
                end
            end
            // Four stages: EMA -> product/endpoints -> division -> reverse/commit.
            // Producer must leave at least 4 clock cycles between sample strobes.
            if(map_pending && data_valid) begin
                product<=(filtered-LOW_CODE)*7'd127;
                endpoint<=filtered<=LOW_CODE ? 2'd1 : filtered>=HIGH_CODE ? 2'd2 : 2'd0;
            end
            if(divide_pending && data_valid) begin
                normalized<=endpoint==1 ? 7'd0 : endpoint==2 ? 7'd127 : quotient[6:0];
            end
            if(commit_pending && data_valid && !sample_valid) begin
                position<=mapped;value_valid<=1;updated<=1;
                changed<=!value_valid || mapped!=position;
            end
        end
    end
endmodule
