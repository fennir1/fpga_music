`timescale 1ns/1ps
// Four-wire SPI, mode 0, MSB first. CS is released between bytes.
module lcd_spi_tx #(parameter integer HALF_CYCLES=4)(
    input wire clk,rst_n,start,dc_in,input wire [7:0] data,
    output reg busy,done,sclk,mosi,cs_n,dc);
    localparam integer CW=(HALF_CYCLES>1)?$clog2(HALF_CYCLES):1;
    reg [CW-1:0] count;
    reg [7:0] shift;
    reg [2:0] bit_index;
    reg finishing;
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin busy<=0;done<=0;sclk<=0;mosi<=0;cs_n<=1;dc<=0;
            count<=0;shift<=0;bit_index<=0;finishing<=0;end
        else begin
            done<=0;
            if(!busy)begin
                if(start)begin busy<=1;cs_n<=0;dc<=dc_in;mosi<=data[7];
                    shift<=data;bit_index<=7;count<=0;finishing<=0;sclk<=0;end
            end else if(count==HALF_CYCLES-1)begin
                count<=0;
                if(finishing)begin cs_n<=1;busy<=0;done<=1;end
                else if(!sclk)sclk<=1;
                else begin
                    sclk<=0;
                    if(bit_index==0)finishing<=1;
                    else begin bit_index<=bit_index-1'b1;shift<={shift[6:0],1'b0};mosi<=shift[6];end
                end
            end else count<=count+1'b1;
        end
    end
endmodule
