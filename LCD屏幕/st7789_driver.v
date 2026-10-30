`timescale 1ns/1ps
// WH 2.0 inch ST7789V2. All interfaces synchronous to clk.
// Hold req_* / pixel_data stable until valid && ready. Coordinates are inclusive.
module st7789_driver #(
    parameter integer CLK_HZ=50000000, SPI_HALF_CYCLES=4,
    parameter integer WIDTH=240, HEIGHT=320,
    parameter [7:0] MADCTL=8'h00,
    parameter integer RESET_MS=100, RELEASE_MS=100, SLEEP_MS=120
)(input wire clk,rst_n,
    input wire req_valid,input wire [15:0] x0,y0,x1,y1,
    output wire req_ready,output reg req_error,
    input wire pixel_valid,input wire [15:0] pixel_data,output wire pixel_ready,
    output reg [15:0] pixel_x,pixel_y,
    output reg init_done,update_done,output wire busy,
    output wire lcd_sclk,lcd_mosi,lcd_cs_n,lcd_dc,output reg lcd_rst_n);
    localparam RST=0,REL=1,INIT=2,SLEEP=3,IDLE=4,WINDOW=5,FETCH=6,
        LOW=7,NEXT=8,SEND=9,WAIT_BYTE=10;
    localparam integer MS_CYCLES=(CLK_HZ/1000>0)?CLK_HZ/1000:1;
    reg [3:0] state,return_state;
    reg [31:0] delay_count;
    reg [6:0] init_index;
    reg [3:0] win_index;
    reg [15:0] left,right,bottom,top,pixel_latch;
    reg [8:0] tx_word;
    wire [8:0] init_word;
    wire tx_busy,tx_done;
    // ROM generated from the supplied lcd_init.c, not a generic ST7789 profile.
    st7789_init_rom #(.MADCTL(MADCTL)) rom(.index(init_index),.word(init_word));
    lcd_spi_tx #(.HALF_CYCLES(SPI_HALF_CYCLES)) spi(.clk(clk),.rst_n(rst_n),
        .start(state==SEND),.dc_in(tx_word[8]),.data(tx_word[7:0]),
        .busy(tx_busy),.done(tx_done),.sclk(lcd_sclk),.mosi(lcd_mosi),.cs_n(lcd_cs_n),.dc(lcd_dc));
    assign req_ready=(state==IDLE);
    assign pixel_ready=(state==FETCH);
    assign busy=(state!=IDLE);
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin state<=RST;return_state<=RST;delay_count<=0;init_index<=0;win_index<=0;
            left<=0;right<=0;bottom<=0;top<=0;pixel_latch<=0;tx_word<=0;
            pixel_x<=0;pixel_y<=0;lcd_rst_n<=0;init_done<=0;update_done<=0;req_error<=0;end
        else begin
            update_done<=0;req_error<=0;
            case(state)
                RST:if(delay_count>=MS_CYCLES*RESET_MS-1)begin
                    delay_count<=0;lcd_rst_n<=1;state<=REL;end
                    else delay_count<=delay_count+1'b1;
                REL:if(delay_count>=MS_CYCLES*RELEASE_MS-1)begin delay_count<=0;state<=INIT;end
                    else delay_count<=delay_count+1'b1;
                INIT:begin
                    tx_word<=init_word;state<=SEND;
                    if(init_index==0)begin return_state<=SLEEP;delay_count<=0;end
                    else if(init_index==57)return_state<=IDLE;
                    else return_state<=INIT;
                    init_index<=init_index+1'b1;
                end
                SLEEP:if(delay_count>=MS_CYCLES*SLEEP_MS-1)begin delay_count<=0;state<=INIT;end
                    else delay_count<=delay_count+1'b1;
                IDLE:begin
                    init_done<=1;
                    if(req_valid)begin
                        if(x0>x1 || y0>y1 || x1>=WIDTH || y1>=HEIGHT)req_error<=1;
                        else begin left<=x0;right<=x1;top<=y0;bottom<=y1;
                            pixel_x<=x0;pixel_y<=y0;win_index<=0;state<=WINDOW;end
                    end
                end
                WINDOW:begin
                    case(win_index)
                        0:tx_word<=9'h02a;
                        1:tx_word<={1'b1,left[15:8]};2:tx_word<={1'b1,left[7:0]};
                        3:tx_word<={1'b1,right[15:8]};4:tx_word<={1'b1,right[7:0]};
                        5:tx_word<=9'h02b;
                        6:tx_word<={1'b1,top[15:8]};7:tx_word<={1'b1,top[7:0]};
                        8:tx_word<={1'b1,bottom[15:8]};9:tx_word<={1'b1,bottom[7:0]};
                        default:tx_word<=9'h02c;
                    endcase
                    state<=SEND;win_index<=win_index+1'b1;
                    return_state<=(win_index==10)?FETCH:WINDOW;
                end
                FETCH:if(pixel_valid)begin pixel_latch<=pixel_data;
                    tx_word<={1'b1,pixel_data[15:8]};state<=SEND;return_state<=LOW;end
                LOW:begin tx_word<={1'b1,pixel_latch[7:0]};state<=SEND;return_state<=NEXT;end
                NEXT:if(pixel_x==right)begin
                    if(pixel_y==bottom)begin state<=IDLE;update_done<=1;end
                    else begin pixel_x<=left;pixel_y<=pixel_y+1'b1;state<=FETCH;end
                end else begin pixel_x<=pixel_x+1'b1;state<=FETCH;end
                SEND:state<=WAIT_BYTE;
                WAIT_BYTE:if(tx_done)state<=return_state;
                default:state<=RST;
            endcase
        end
    end
endmodule
