`timescale 1ns/1ps
// Double-buffer bitmap producer with Bresenham interpolation. No backpressure.
module xy_trace_capture #(parameter integer POINTS=2048)(
    input wire clk,rst_n,sample_valid,input wire signed [15:0] x,y,input wire ack_toggle,
    output reg req_toggle,published_bank,activity_toggle,
    output reg wr_en,output reg [14:0] wr_addr,output reg wr_data);
    localparam CLEAR=0,WAIT_POINT=1,PLOT=2,PUBLISH=3,WAIT_ACK=4;
    reg [2:0] state;reg bank,ack_meta,ack_sync,have_previous;
    reg [13:0] clear_address;reg [15:0] points;reg [8:0] activity_count;
    reg [6:0] cx,cy,tx,ty;reg sx,sy;
    reg signed [9:0] dx,dy,error;
    wire [6:0] new_x=x[15:9]^7'h40,new_y=~(y[15:9]^7'h40);
    wire signed [9:0] delta_x=$signed({3'b0,new_x})-$signed({3'b0,cx});
    wire signed [9:0] delta_y=$signed({3'b0,new_y})-$signed({3'b0,cy});
    wire signed [9:0] abs_x=delta_x[9]?-delta_x:delta_x;
    wire signed [9:0] abs_y=delta_y[9]?-delta_y:delta_y;
    wire signed [10:0] twice_error=$signed(error)<<<1;
    reg signed [9:0] next_error;reg [6:0] next_x,next_y;
    always @*begin
        next_error=error;next_x=cx;next_y=cy;
        if(twice_error>=dy)begin next_error=next_error+dy;next_x=sx?cx+1'b1:cx-1'b1;end
        if(twice_error<=dx)begin next_error=next_error+dx;next_y=sy?cy+1'b1:cy-1'b1;end
    end
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin state<=CLEAR;bank<=0;req_toggle<=0;published_bank<=0;
            ack_meta<=0;ack_sync<=0;have_previous<=0;clear_address<=0;points<=0;
            activity_toggle<=0;activity_count<=0;wr_en<=0;wr_addr<=0;wr_data<=0;
            cx<=0;cy<=0;tx<=0;ty<=0;sx<=0;sy<=0;dx<=0;dy<=0;error<=0;end
        else begin
            ack_meta<=ack_toggle;ack_sync<=ack_meta;wr_en<=0;
            if(sample_valid)begin
                if(activity_count==511)begin activity_count<=0;activity_toggle<=~activity_toggle;end
                else activity_count<=activity_count+1'b1;
            end
            case(state)
            CLEAR:begin
                wr_en<=1;wr_data<=0;wr_addr<={bank,clear_address};clear_address<=clear_address+1'b1;
                if(clear_address==16383)begin points<=0;have_previous<=0;state<=WAIT_POINT;end
            end
            WAIT_POINT:if(sample_valid)begin
                tx<=new_x;ty<=new_y;
                if(!have_previous)begin cx<=new_x;cy<=new_y;have_previous<=1;end
                else begin dx<=abs_x;dy<=-abs_y;error<=abs_x-abs_y;sx<=new_x>=cx;sy<=new_y>=cy;end
                state<=PLOT;
            end
            PLOT:begin
                wr_en<=1;wr_data<=1;wr_addr<={bank,cy,cx};
                if(cx==tx&&cy==ty)begin
                    if(points==POINTS-1)state<=PUBLISH;
                    else begin points<=points+1'b1;state<=WAIT_POINT;end
                end else begin cx<=next_x;cy<=next_y;error<=next_error;end
            end
            PUBLISH:begin published_bank<=bank;req_toggle<=~req_toggle;state<=WAIT_ACK;end
            WAIT_ACK:if(ack_sync==req_toggle)begin bank<=~bank;clear_address<=0;state<=CLEAR;end
            endcase
        end
    end
endmodule


