`timescale 1ns/1ps

// Stereo version of music_pt8211_tx.
//
// PT8211 format: 16-bit LSB/right-justified words, two words per frame.
// WS=0 carries the left word, WS=1 carries the right word, MSB first.
// The frame rate and BCK timing are identical to the mono transmitter:
//   average Fs = 48 kHz, average BCK = 1.536 MHz at a 50 MHz clk.
//
// idata_l and idata_r are captured together on idata_valid.  The current
// frame is locked in frame_samples, while ready_l/ready_r keep the newest
// complete pair for the next frame.  This is the same one-frame buffer as the
// mono module, extended to two channels.
module music_pt8211_tx_stereo #(
    parameter integer CLK_HZ = 50000000,
    parameter integer SAMPLE_RATE = 48000
)(
    input  wire               clk,
    input  wire               rst_n,
    input  wire signed [15:0] idata_l,
    input  wire signed [15:0] idata_r,
    input  wire               idata_valid,
    output reg                sample_ce,
    output reg                bck,
    output reg                ws,
    output reg                din
);
    localparam [32:0] HALF_RATE = SAMPLE_RATE * 64;
    localparam [32:0] CLK_RATE  = CLK_HZ;

    reg  [31:0] accumulator;
    wire [32:0] sum         = {1'b0, accumulator} + HALF_RATE;
    wire [32:0] wrapped_sum = sum - CLK_RATE;

    reg [4:0]  bit_count;
    reg [15:0] ready_l;
    reg [15:0] ready_r;
    reg [31:0] frame_samples; // {left, right}, shifted out from bit 31 down

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            accumulator   <= 32'd0;
            bit_count     <= 5'd0;
            ready_l       <= 16'd0;
            ready_r       <= 16'd0;
            frame_samples <= 32'd0;
            sample_ce     <= 1'b0;
            bck           <= 1'b1;
            ws            <= 1'b0;
            din           <= 1'b0;
        end else begin
            sample_ce <= 1'b0;

            if (idata_valid) begin
                ready_l <= idata_l;
                ready_r <= idata_r;
            end

            if (sum >= CLK_RATE) begin
                accumulator <= wrapped_sum[31:0];
                bck <= !bck;

                if (bck) begin // this sys_clk edge creates a FALLING BCK edge
                    ws <= bit_count[4];
                    bit_count <= bit_count + 1'b1;

                    if (bit_count == 5'd0) begin
                        // Request the next sample; the current frame stays locked.
                        sample_ce <= 1'b1;
                        if (idata_valid) begin
                            frame_samples <= {idata_l, idata_r};
                            din <= idata_l[15];
                        end else begin
                            frame_samples <= {ready_l, ready_r};
                            din <= ready_l[15];
                        end
                    end else begin
                        // bit_count 1..15 -> left bits 14..0
                        // bit_count 16..31 -> right bits 15..0
                        din <= frame_samples[5'd31 - bit_count];
                    end
                end
            end else begin
                accumulator <= sum[31:0];
            end
        end
    end
endmodule

