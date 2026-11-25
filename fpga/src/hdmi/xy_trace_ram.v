`timescale 1ns/1ps
module xy_trace_ram(input wire wr_clk,wr_en,input wire [14:0] wr_addr,input wire wr_data,
    input wire rd_clk,rd_en,input wire [14:0] rd_addr,output reg rd_data);
    reg bitmap[0:32767] /* synthesis syn_ramstyle="block_ram" */;
    always @(posedge wr_clk)if(wr_en)bitmap[wr_addr]<=wr_data;
    always @(posedge rd_clk)if(rd_en)rd_data<=bitmap[rd_addr];
endmodule


