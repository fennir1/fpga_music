`timescale 1ns/1ps
// Onboard WS2812: 50 MHz, 1.26 us/bit, 360/700 ns high, 300 us latch.
module status_rgb(
    input wire clk, rst_n,
    input wire [23:0] grb,
    output reg pin
);
    reg active;
    reg [23:0] frame;
    reg [4:0] bit_index;
    reg [13:0] count;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin active<=0; frame<=0; bit_index<=23; count<=0; pin<=0; end
        else if (!active) begin
            pin<=0;
            if (count==14999) begin count<=0; frame<=grb; bit_index<=23; active<=1; end
            else count<=count+1'b1;
        end else begin
            pin <= count < (frame[bit_index] ? 35 : 18);
            if (count==62) begin
                count<=0;
                if (bit_index==0) active<=0;
                else bit_index<=bit_index-1'b1;
            end else count<=count+1'b1;
        end
    end
endmodule

