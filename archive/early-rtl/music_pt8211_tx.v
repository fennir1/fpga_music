`timescale 1ns/1ps

// Same 16-bit/channel format and frame buffering as audio_drive.v, implemented
// with enables on 50 MHz instead of posedge of a separately generated clock.
module music_pt8211_tx #(
    parameter integer CLK_HZ=50000000, SAMPLE_RATE=48000
)(
    input wire clk, rst_n,
    input wire signed [15:0] idata,
    input wire idata_valid,
    output reg sample_ce,
    output reg bck, ws, din
);
    localparam [32:0] HALF_RATE = SAMPLE_RATE*64;
    localparam [32:0] CLK_RATE = CLK_HZ;
    reg [31:0] accumulator;
    wire [32:0] sum = {1'b0,accumulator}+HALF_RATE;
    wire [32:0] wrapped_sum = sum-CLK_RATE;
    reg [4:0] bit_count;
    reg [15:0] ready_sample, frame_sample;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            accumulator<=0; bit_count<=0;
            ready_sample<=0; frame_sample<=0;
            sample_ce<=0; bck<=1; ws<=0; din<=0;
        end else begin
            sample_ce <= 0;
            if (idata_valid) ready_sample <= $unsigned(idata);
            if (sum >= CLK_RATE) begin
                accumulator <= wrapped_sum[31:0];
                bck <= !bck;
                if (bck) begin // this sys_clk edge creates a FALLING BCK edge
                    ws <= bit_count[4];
                    bit_count <= bit_count+1'b1;
                    if (bit_count == 0) begin
                        // Request next frame's sample. Current frame stays locked.
                        sample_ce <= 1;
                        if (idata_valid) begin frame_sample<=$unsigned(idata); din<=idata[15]; end
                        else begin frame_sample<=ready_sample; din<=ready_sample[15]; end
                    end else din <= frame_sample[4'd15-bit_count[3:0]];
                end
            end else accumulator <= sum[31:0];
        end
    end
endmodule
