`timescale 1ns/1ps
// Y is exactly 32 submitted samples behind X. Used only by the mono demo.
module pcm_delay32(input wire clk,rst_n,valid,input wire signed [15:0] sample,
    output reg out_valid,output reg signed [15:0] x,y);
    reg signed [15:0] history[0:31];reg [4:0] position;reg [5:0] filled;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin position<=0;filled<=0;out_valid<=0;x<=0;y<=0;end
        else begin
            out_valid<=0;
            if(valid)begin
                history[position]<=sample;position<=position+1'b1;
                if(filled<32)filled<=filled+1'b1;
                else begin x<=sample;y<=history[position];out_valid<=1;end
            end
        end
    end
endmodule
