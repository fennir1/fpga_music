`timescale 1ns/1ps
// Adapted from RGB灯带/ws2812_chain.v. Same MSB-first GRB frame layout/API.
// Registered pin and fixed-head shift replace the variable 384:1 bit mux.
module music_argb_ws2812 #(
    parameter integer PIXELS=16
)(
    input wire clk,rst_n,start,
    input wire [PIXELS*24-1:0] colors,
    output wire ready,
    output reg pin
);
    localparam integer WIDTH=PIXELS*24;
    localparam integer INDEX_W=(WIDTH>1)?$clog2(WIDTH):1;
    localparam RESET=0,IDLE=1,SEND=2;
    reg [1:0] state;
    reg [13:0] reset_count;
    reg [5:0] bit_count;
    reg [INDEX_W-1:0] bit_index;
    reg [WIDTH-1:0] shift;
    assign ready=(state==IDLE);
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin
            state<=RESET;reset_count<=0;bit_count<=0;bit_index<=0;shift<=0;pin<=0;
        end else case(state)
            RESET:begin
                pin<=0;
                if(reset_count==14999)begin reset_count<=0;state<=IDLE;end
                else reset_count<=reset_count+1'b1;
            end
            IDLE:begin
                pin<=0;
                if(start)begin shift<=colors;bit_count<=0;bit_index<=0;state<=SEND;end
            end
            SEND:begin
                pin<=(bit_count<(shift[WIDTH-1]?6'd35:6'd18));
                if(bit_count==62)begin
                    bit_count<=0;shift<=shift<<1;
                    if(bit_index==WIDTH-1)begin state<=RESET;reset_count<=0;end
                    else bit_index<=bit_index+1'b1;
                end else bit_count<=bit_count+1'b1;
            end
            default:begin state<=RESET;reset_count<=0;pin<=0;end
        endcase
    end
`ifndef SYNTHESIS
    initial if(PIXELS<1)$fatal(1,"PIXELS must be positive");
`endif
endmodule
