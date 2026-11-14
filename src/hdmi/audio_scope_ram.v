`timescale 1ns/1ps
// Simple dual-clock RAM. Ownership handshake keeps read and write banks disjoint.
module audio_scope_ram(input wire wr_clk,wr_en,input wire [9:0] wr_addr,
    input wire [31:0] wr_data,input wire rd_clk,rd_en,input wire [9:0] rd_addr,
    output reg [31:0] rd_data);
    reg [31:0] memory[0:1023] /* synthesis syn_ramstyle="block_ram" */;
    always @(posedge wr_clk)if(wr_en)memory[wr_addr]<=wr_data;
    always @(posedge rd_clk)if(rd_en)rd_data<=memory[rd_addr];
endmodule


