`timescale 1ns/1ps
// ============================================================================
// video_pattern.v -- eight vertical colour bars, the bring-up picture.
//
// Contract shared by every content module in this directory: (x, y, de) in,
// (r, g, b) out, SAME cycle (combinational output).  A module that needs a
// register internally must pipeline its own (x, y, de) so the contract holds.
//
// The last bar is dark grey (0x20) instead of pure black on purpose: a black
// bar and a dead source look identical on a monitor, and during bring-up the
// difference matters.
//
// Bar 0 white / 1 yellow / 2 cyan / 3 green / 4 magenta / 5 red / 6 blue /
// 7 dark grey.
// ============================================================================
module video_pattern #(
    parameter integer H_ACTIVE = 640,
    parameter integer V_ACTIVE = 480
)(
    input  wire [11:0] x,
    input  wire [11:0] y,
    input  wire        de,
    output reg  [7:0]  r,
    output reg  [7:0]  g,
    output reg  [7:0]  b
);

    localparam integer BAR_W = H_ACTIVE / 8;

    wire [2:0] bar = (x >= 7*BAR_W) ? 3'd7 :
                     (x >= 6*BAR_W) ? 3'd6 :
                     (x >= 5*BAR_W) ? 3'd5 :
                     (x >= 4*BAR_W) ? 3'd4 :
                     (x >= 3*BAR_W) ? 3'd3 :
                     (x >= 2*BAR_W) ? 3'd2 :
                     (x >= 1*BAR_W) ? 3'd1 : 3'd0;

    always @(*) begin
        if (!de || (y >= V_ACTIVE)) begin
            r = 8'h00;
            g = 8'h00;
            b = 8'h00;
        end else begin
            case (bar)
                3'd0:    begin r = 8'hFF; g = 8'hFF; b = 8'hFF; end
                3'd1:    begin r = 8'hFF; g = 8'hFF; b = 8'h00; end
                3'd2:    begin r = 8'h00; g = 8'hFF; b = 8'hFF; end
                3'd3:    begin r = 8'h00; g = 8'hFF; b = 8'h00; end
                3'd4:    begin r = 8'hFF; g = 8'h00; b = 8'hFF; end
                3'd5:    begin r = 8'hFF; g = 8'h00; b = 8'h00; end
                3'd6:    begin r = 8'h00; g = 8'h00; b = 8'hFF; end
                default: begin r = 8'h20; g = 8'h20; b = 8'h20; end
            endcase
        end
    end

endmodule
