`timescale 1ns/1ps
// 50MHz: 63 clocks/bit, T0H=360ns, T1H=700ns, reset low >=300us.
// First pixel is the most significant 24 bits, GRB order, MSB first.
module ws2812_chain #(parameter integer PIXELS=16)(
    input wire clk, rst_n, start,
    input wire [PIXELS*24-1:0] colors,
    output wire ready, pin
);
    localparam RESET=0, IDLE=1, SEND=2;
    reg [1:0] state;
    reg [13:0] count;
    reg [$clog2(PIXELS*24)-1:0] bit_index;
    reg [PIXELS*24-1:0] snapshot;
    assign ready=state==IDLE;
    assign pin=(state==SEND) && count < (snapshot[bit_index] ? 35 : 18);
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin state<=RESET;count<=0;bit_index<=0;snapshot<=0;end
        else case(state)
            RESET: if(count==14999) begin count<=0;state<=IDLE;end
                   else count<=count+1'b1;
            IDLE: if(start) begin
                snapshot<=colors;bit_index<=PIXELS*24-1;count<=0;state<=SEND;
            end
            SEND: if(count==62) begin
                count<=0;
                if(bit_index==0) state<=RESET;
                else bit_index<=bit_index-1'b1;
            end else count<=count+1'b1;
            default: begin state<=RESET;count<=0;end
        endcase
    end
endmodule
