`timescale 1ns/1ps
// Portrait: white border, eight RGB565 bars, checkerboard, moving green meter.
module lcd_test_pattern(input wire [15:0] x,y,input wire [7:0] phase,output reg [15:0] color);
    always @* begin
        if(x==0 || x==239 || y==0 || y==319)color=16'hffff;
        else if(y<224)begin
            if(x<30)color=16'hffff;else if(x<60)color=16'hffe0;
            else if(x<90)color=16'h07ff;else if(x<120)color=16'h07e0;
            else if(x<150)color=16'hf81f;else if(x<180)color=16'hf800;
            else if(x<210)color=16'h001f;else color=0;
        end else if(y<272)color=(x[4]^y[4])?16'hffff:16'h0000;
        else color=(x<({8'd0,phase} < 16'd238 ? {8'd0,phase}+16'd1 : 16'd239))?16'h07e0:16'h1082;
    end
endmodule
