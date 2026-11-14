`timescale 1ns/1ps
// Active video starts at (0,0), followed by front porch, sync, back porch.
module video_timing #(
    parameter integer H_ACTIVE=1024,H_FRONT=160,H_SYNC=20,H_BACK=140,
    parameter integer V_ACTIVE=600,V_FRONT=12,V_SYNC=3,V_BACK=20
)(input wire clk,rst_n, output reg [11:0] x,y,
  output wire de,hs,vs,frame_end);
    localparam integer HT=H_ACTIVE+H_FRONT+H_SYNC+H_BACK;
    localparam integer VT=V_ACTIVE+V_FRONT+V_SYNC+V_BACK;
    assign de=(x<H_ACTIVE)&&(y<V_ACTIVE);
    assign hs=(x>=H_ACTIVE+H_FRONT)&&(x<H_ACTIVE+H_FRONT+H_SYNC);
    assign vs=(y>=V_ACTIVE+V_FRONT)&&(y<V_ACTIVE+V_FRONT+V_SYNC);
    assign frame_end=(x==HT-1)&&(y==VT-1);
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin x<=0;y<=0;end
        else if(x==HT-1) begin
            x<=0;
            if(y==VT-1)y<=0;else y<=y+1'b1;
        end else x<=x+1'b1;
    end
endmodule


