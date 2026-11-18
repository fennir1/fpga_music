`timescale 1ns/1ps
// Passive PCM observer mailbox. The audio producer is NEVER stalled.
// Contract: both resets derive from the SAME asynchronous reset condition;
// each clock domain releases its own reset synchronously.
// sample_hold stays fixed from request until the returned acknowledgement.
// The destination waits an extra cycle after the two-flop request synchronizer.
module fft_sample_cdc (
    input wire audio_clk, audio_rst_n,
    input wire sample_valid,
    input wire signed [15:0] sample,
    input wire [7:0] meta,output reg [7:0] fft_meta,
    output wire sample_ready,
    output reg overrun,
    input wire fft_clk, fft_rst_n,
    output reg fft_valid,
    (* syn_preserve = 1 *) output reg signed [15:0] fft_sample
);
    (* syn_preserve = 1 *) reg signed [15:0] sample_hold;
    reg [7:0] meta_hold;
    reg req_toggle, ack_toggle;
    (* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg ack_meta, ack_sync;
    (* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg req_meta, req_sync;
    reg settle;
    assign sample_ready = audio_rst_n && (req_toggle == ack_sync);

    always @(posedge audio_clk or negedge audio_rst_n) begin
        if (!audio_rst_n) begin
            sample_hold <= 16'sd0;meta_hold<=0;
            req_toggle <= 1'b0;
            ack_meta <= 1'b0;
            ack_sync <= 1'b0;
            overrun <= 1'b0;
        end else begin
            ack_meta <= ack_toggle;
            ack_sync <= ack_meta;
            if (sample_valid) begin
                if (sample_ready) begin
                    sample_hold <= sample;meta_hold<=meta;
                    req_toggle <= ~req_toggle;
                end else begin
                    // Diagnostic only: do not feed back to the sound engine.
                    overrun <= 1'b1;
                end
            end
        end
    end

    always @(posedge fft_clk or negedge fft_rst_n) begin
        if (!fft_rst_n) begin
            req_meta <= 1'b0;
            req_sync <= 1'b0;
            settle <= 1'b0;
            ack_toggle <= 1'b0;
            fft_valid <= 1'b0;
            fft_sample <= 16'sd0;fft_meta<=0;
        end else begin
            req_meta <= req_toggle;
            req_sync <= req_meta;
            fft_valid <= 1'b0;
            if (settle) begin
                fft_sample <= sample_hold;fft_meta<=meta_hold;
                fft_valid <= 1'b1;
                ack_toggle <= req_sync;
                settle <= 1'b0;
            end else if (req_sync != ack_toggle) begin
                settle <= 1'b1;
            end
        end
    end
endmodule

