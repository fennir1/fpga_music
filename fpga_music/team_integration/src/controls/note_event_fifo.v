`timescale 1ns/1ps
// Complete snapshots, synchronous read. pop on edge N -> read_data after N.
// No reset on storage: count=0 makes uninitialized entries unreachable.
module note_event_fifo #(
    parameter integer WIDTH=192,
    parameter integer DEPTH=16
)(
    input wire clk, rst_n, flush,
    input wire push, pop,
    input wire [WIDTH-1:0] write_data,
    output reg [WIDTH-1:0] read_data,
    output wire empty, full, write_ready
);
    localparam integer PW=DEPTH>1 ? $clog2(DEPTH) : 1;
    localparam integer CW=$clog2(DEPTH+1);
    reg [WIDTH-1:0] memory [0:DEPTH-1];
    reg [PW-1:0] rd_ptr, wr_ptr;
    reg [CW-1:0] count;
    wire take=pop && !empty;
    wire put=push && write_ready;
    assign empty=count==0;
    assign full=count==DEPTH;
    assign write_ready=!full || take;
    always @(posedge clk) begin
        if(rst_n && !flush) begin
            if(put) memory[wr_ptr]<=write_data;
            if(take) read_data<=memory[rd_ptr];
        end
    end
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin rd_ptr<=0;wr_ptr<=0;count<=0;end
        else if(flush) begin rd_ptr<=0;wr_ptr<=0;count<=0;end
        else begin
            if(take) rd_ptr<=rd_ptr==DEPTH-1 ? 0 : rd_ptr+1'b1;
            if(put) wr_ptr<=wr_ptr==DEPTH-1 ? 0 : wr_ptr+1'b1;
            case({put,take})
                2'b10:count<=count+1'b1;
                2'b01:count<=count-1'b1;
                default:begin end
            endcase
        end
    end
`ifndef SYNTHESIS
    initial if(DEPTH<2 || WIDTH<1) $fatal(1,"Invalid event FIFO size");
`endif
endmodule
