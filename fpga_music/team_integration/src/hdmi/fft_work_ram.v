`timescale 1ns/1ps
module fft_work_ram(input wire clk,we,re,input wire [9:0] addr,
    input wire [35:0] wd,output reg [35:0] q);
    reg [35:0] words[0:1023] /* synthesis syn_ramstyle="block_ram" */;
    always @(posedge clk)begin
        if(we)words[addr]<=wd;
        if(re)q<=words[addr];
    end
endmodule


