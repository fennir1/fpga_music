`timescale 1ns/1ps
// audio_gain_stereo.v -- stereo master volume after the effects unit.
//
// Same arithmetic as audio_gain.v, applied independently to both channels:
//   sample_out = floor(sample_in * master_volume / 128)
//
// master_volume is shared by left and right, so the stereo image does not
// change when the encoder moves.  The module adds one register stage and
// asserts sample_out_valid one clk after sample_in_valid.
module audio_gain_stereo (
    input  wire               clk,
    input  wire               rst_n,
    input  wire signed [15:0] sample_in_l,
    input  wire signed [15:0] sample_in_r,
    input  wire               sample_in_valid,
    input  wire        [6:0]  master_volume,
    output reg  signed [15:0] sample_out_l,
    output reg  signed [15:0] sample_out_r,
    output reg                sample_out_valid
);
    // Pad with a zero so 127 is treated as +127, not as a negative number.
    wire signed [7:0]  volume_positive;
    wire signed [23:0] product_l;
    wire signed [23:0] product_r;
    wire signed [23:0] scaled_l;
    wire signed [23:0] scaled_r;

    assign volume_positive = $signed({1'b0, master_volume});
    assign product_l       = sample_in_l * volume_positive;
    assign product_r       = sample_in_r * volume_positive;
    assign scaled_l        = product_l >>> 7;
    assign scaled_r        = product_r >>> 7;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sample_out_l     <= 16'sd0;
            sample_out_r     <= 16'sd0;
            sample_out_valid <= 1'b0;
        end else begin
            sample_out_valid <= sample_in_valid;
            if (sample_in_valid) begin
                // Gain is below 1, so the result stays in the 16-bit range.
                sample_out_l <= scaled_l[15:0];
                sample_out_r <= scaled_r[15:0];
            end
        end
    end
endmodule
