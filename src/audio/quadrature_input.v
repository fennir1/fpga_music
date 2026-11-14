`timescale 1ns/1ps
module quadrature_input #(
    parameter integer FILTER_CYCLES=2500,
    parameter integer TRANSITIONS_PER_STEP=4,
    parameter integer REVERSE=0
)(
    input wire clk, rst_n, a, b,
    output wire [1:0] ab,
    output reg step_up, step_down,
    output reg signed [15:0] position,
    output reg [15:0] up_count, down_count, invalid_count
);
    wire ready;
    reg armed;
    reg [1:0] previous;
    reg signed [3:0] partial;
    reg signed [2:0] delta;
    input_filter #(.WIDTH(2), .STABLE_CYCLES(FILTER_CYCLES)) filter(
        .clk(clk), .rst_n(rst_n), .pin({a,b}), .stable(ab), .ready(ready));
    // Positive sequence: 11 -> 01 -> 00 -> 10 -> 11. Swap A/B to reverse.
    always @* begin
        case ({previous,ab})
            4'b1101,4'b0100,4'b0010,4'b1011: delta = REVERSE ? -1 : 1;
            4'b1110,4'b1000,4'b0001,4'b0111: delta = REVERSE ? 1 : -1;
            default: delta = 0;
        endcase
    end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            armed <= 0; previous <= 3; partial <= 0;
            step_up <= 0; step_down <= 0; position <= 0;
            up_count <= 0; down_count <= 0; invalid_count <= 0;
        end else begin
            step_up <= 0; step_down <= 0;
            if (ready && !armed) begin armed <= 1; previous <= ab; end
            else if (armed && ab != previous) begin
                previous <= ab;
                if ((ab ^ previous) == 2'b11) begin
                    partial <= 0; invalid_count <= invalid_count+1'b1;
                end else if (delta == 1) begin
                    if (partial == TRANSITIONS_PER_STEP-1) begin
                        partial <= 0; step_up <= 1;
                        position <= position+1'b1; up_count <= up_count+1'b1;
                    end else partial <= partial+1'b1;
                end else if (delta == -1) begin
                    if (partial == -(TRANSITIONS_PER_STEP-1)) begin
                        partial <= 0; step_down <= 1;
                        position <= position-1'b1; down_count <= down_count+1'b1;
                    end else partial <= partial-1'b1;
                end
            end
        end
    end
endmodule

