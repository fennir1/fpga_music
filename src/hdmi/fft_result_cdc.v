`timescale 1ns/1ps
// FFT result mailbox: latch a stable complete 32-band snapshot, then commit
// at frame_end. The FFT must hold result until ack returns (WAIT_ACK).
// Same common-reset contract as fft_sample_cdc; no independent endpoint reset.
module fft_result_cdc #(
    parameter integer PIXEL_HZ = 25625000
)(
    input wire pixel_clk, pixel_rst_n, frame_end,
    input wire result_toggle,
    input wire [255:0] result,
    output reg ack_toggle,
    output reg [255:0] heights,
    output wire alive
);
    localparam [1:0] WAIT_REQ=0, SETTLE=1, WAIT_FRAME=2;
    localparam [31:0] STALE_CYCLES = PIXEL_HZ/4;
    (* ASYNC_REG = "TRUE", syn_preserve = 1 *) reg req_meta, req_sync;
    reg [1:0] state;
    (* syn_preserve = 1 *) reg [255:0] result_hold;
    reg pending_toggle, valid;
    reg [31:0] age;
    assign alive = valid && (age < STALE_CYCLES);

    always @(posedge pixel_clk or negedge pixel_rst_n) begin
        if (!pixel_rst_n) begin
            req_meta <= 1'b0;
            req_sync <= 1'b0;
            state <= WAIT_REQ;
            result_hold <= 256'd0;
            heights <= 256'd0;
            pending_toggle <= 1'b0;
            ack_toggle <= 1'b0;
            valid <= 1'b0;
            age <= STALE_CYCLES;
        end else begin
            req_meta <= result_toggle;
            req_sync <= req_meta;
            if (age < STALE_CYCLES) age <= age + 1'b1;
            case (state)
                WAIT_REQ: if (req_sync != ack_toggle) begin
                    pending_toggle <= req_sync;
                    state <= SETTLE;
                end
                SETTLE: begin
                    result_hold <= result;
                    state <= WAIT_FRAME;
                end
                WAIT_FRAME: if (frame_end) begin
                    heights <= result_hold;
                    ack_toggle <= pending_toggle;
                    valid <= 1'b1;
                    age <= 32'd0;
                    state <= WAIT_REQ;
                end
                default: state <= WAIT_REQ;
            endcase
        end
    end
endmodule
