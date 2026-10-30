`timescale 1ns/1ps
module lcd_report #(parameter integer CLK_HZ=50000000)(
    input wire clk,rst_n,locked,frames_alive,input wire [15:0] frames,
    output wire tx);
    // ROM below uses explicit prefix/suffix indexing; no run-time division.
    localparam [8*22-1:0] PREFIX="LCD01 240x320 SPI6250 ";
    reg [31:0] timer;
    reg sending,waiting;
    reg [5:0] index;
    reg snap_lock,snap_alive;
    reg [15:0] snap_frames;
    reg start;
    wire busy,done;
    reg [7:0] ch;
    function [7:0] hexchar;input [3:0] v;
        begin hexchar=(v<10)?8'd48+v:8'd55+v;end
    endfunction
    always @* begin
        if(index<22)ch=PREFIX >> ((21-index)*8);
        else case(index)
            22:ch="L";23:ch=snap_lock?"1":"0";24:ch=" ";
            25:ch="A";26:ch=snap_alive?"1":"0";27:ch=" ";28:ch="F";
            29:ch=hexchar(snap_frames[15:12]);30:ch=hexchar(snap_frames[11:8]);
            31:ch=hexchar(snap_frames[7:4]);32:ch=hexchar(snap_frames[3:0]);
            33:ch=13;default:ch=10;
        endcase
    end
    uart_tx #(.CLK_HZ(CLK_HZ)) uart(.clk(clk),.rst_n(rst_n),.start(start),.data(ch),.tx(tx),.busy(busy),.done(done));
    always @(posedge clk or negedge rst_n)begin
        if(!rst_n)begin timer<=0;sending<=0;waiting<=0;index<=0;start<=0;snap_lock<=0;snap_alive<=0;snap_frames<=0;end
        else begin
            start<=0;
            if(!sending)begin
                if(timer==CLK_HZ-1)begin
                    timer<=0;sending<=1;index<=0;waiting<=0;
                    snap_lock<=locked;snap_alive<=frames_alive;snap_frames<=frames;
                end else timer<=timer+1'b1;
            end else if(!waiting&&!busy&&!start)begin start<=1;waiting<=1;end
            else if(waiting&&done)begin
                waiting<=0;
                if(index==34)sending<=0;else index<=index+1'b1;
            end
        end
    end
endmodule
