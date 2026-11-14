module dvi_tx_tmds_phy(
    input  wire       pixel_clock,
    input  wire       ddr_bit_clock,
    input  wire       reset,
    input  wire [9:0] data,
    output wire [1:0] tmds_lane
);
    // Hold reset through four falling pixel-clock edges after startup.
    (* syn_preserve = 1 *) reg [3:0] reset_pipe;
    always @(negedge pixel_clock or posedge reset) begin
        if (reset)
            reset_pipe <= 4'b1111;
        else
            reset_pipe <= {reset_pipe[2:0], 1'b0};
    end

    // Transfer the release to the serial clock in two stages per lane.
    // Keep the pixel-to-serial data path and OSER10 RESET checks timed.
    (* syn_preserve = 1 *) reg [1:0] serial_reset_pipe;
    always @(negedge ddr_bit_clock or posedge reset) begin
        if (reset)
            serial_reset_pipe <= 2'b11;
        else
            serial_reset_pipe <= {serial_reset_pipe[0], reset_pipe[3]};
    end

    wire dq_tmds;
    OSER10 tmds_serdes_inst0 (
        .Q(dq_tmds),
        .D0(data[0]),
        .D1(data[1]),
        .D2(data[2]),
        .D3(data[3]),
        .D4(data[4]),
        .D5(data[5]),
        .D6(data[6]),
        .D7(data[7]),
        .D8(data[8]),
        .D9(data[9]),
        .PCLK(pixel_clock),
        .FCLK(ddr_bit_clock),
        .RESET(serial_reset_pipe[1])
    );

    ELVDS_OBUF tmds_bufds_isnt0 (
        .I(dq_tmds),
        .O(tmds_lane[1]),
        .OB(tmds_lane[0])
    );
endmodule
