`timescale 1ns/1ps
// Two-flop synchronizer followed by consecutive stable samples.
module input_filter #(parameter integer WIDTH=1, STABLE_CYCLES=250000)(
    input wire clk, rst_n,
    input wire [WIDTH-1:0] pin,
    output reg [WIDTH-1:0] stable,
    output reg ready
);
    localparam integer CW = (STABLE_CYCLES < 2) ? 1 : $clog2(STABLE_CYCLES);
    reg [WIDTH-1:0] meta, sync_pin, candidate;
    reg [CW-1:0] count;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            meta <= {WIDTH{1'b1}}; sync_pin <= {WIDTH{1'b1}};
            candidate <= {WIDTH{1'b1}}; stable <= {WIDTH{1'b1}};
            count <= 0; ready <= 0;
        end else begin
            meta <= pin; sync_pin <= meta;
            if (sync_pin != candidate) begin
                candidate <= sync_pin; count <= 0;
            end else if (!ready || stable != candidate) begin
                if (count == STABLE_CYCLES-1) begin
                    stable <= candidate; ready <= 1; count <= 0;
                end else count <= count + 1'b1;
            end else count <= 0;
        end
    end
endmodule

