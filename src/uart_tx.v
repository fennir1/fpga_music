`timescale 1ns/1ps
module uart_tx #(
    parameter integer CLK_HZ=50000000, parameter integer BAUD=115200
)(input wire clk, input wire rst_n, input wire start, input wire [7:0] data,
  output reg tx, output reg busy, output reg done);
    localparam integer DIV=(CLK_HZ+BAUD/2)/BAUD;
    reg [9:0] frame;
    reg [3:0] index;
    integer count;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin tx<=1; busy<=0; done<=0; frame<=10'h3FF; index<=0; count<=0; end
        else begin
            done<=0;
            if(!busy) begin
                tx<=1;
                if(start) begin frame<={1'b1,data,1'b0}; tx<=0; index<=0; count<=0; busy<=1; end
            end else if(count==DIV-1) begin
                count<=0;
                if(index==9) begin tx<=1; busy<=0; done<=1; end
                else begin index<=index+1'b1; tx<=frame[index+1'b1]; end
            end else count<=count+1;
        end
    end
endmodule

