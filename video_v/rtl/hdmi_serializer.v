`timescale 1ns/1ps
// ============================================================================
// hdmi_serializer.v -- three TMDS data lanes + the clock lane to four
// differential pairs.
//
// Each lane is one OSER10 (10:1, two bits per FCLK period, so FCLK = 5 x PCLK)
// followed by a differential output buffer.  D0 is shifted out first, which is
// what DVI requires (LSB first).  That order is not assumed: it was checked
// against Gowin's behavioural model in simlib/gw5a/prim_sim.v, where d_reg0
// loads {D9..D0} and the shift register drops d_reg2[0] and d_reg2[1] first.
//
// ELVDS_OBUF, not TLVDS_OBUF: emulated LVDS at 3.3 V.  Bank 3 on this board is
// fed at 3.3 V (the dock's VCCO* rail, test points TP20..TP23), so the true
// LVDS25 buffer (a 2.5 V, current-mode cell) is not available there.  The
// board is built for the emulated arrangement anyway: each pair has 49.9 ohm
// pull-ups to the DVI 3.3 V rail and 100 nF AC coupling to the connector, so
// the connector side sits at the sink's common mode regardless of the driver's.
// The matching constraint is IO_TYPE=LVCMOS33D DRIVE=8 (see synth/hdmi_top.cst);
// LVCMOS33D is also what Sipeed-era Tang Mega 138K DVI projects use on these
// exact pins.  For a board whose bank really is 2.5 V, swap this one instance
// for TLVDS_OBUF and the constraint for IO_TYPE=LVDS25.
//
// The clock lane sends the constant word 10'b1111100000.  Ten bits through
// the same serializer at the same FCLK is exactly a 50 % square wave at the
// pixel rate, and running it through an identical primitive keeps its skew
// matched to the data lanes.  (Some Gowin examples build the clock lane from
// CLKDIV DIV_MODE="5" + ODDR instead; that has its own alignment story, so
// try this one first and keep that as the fallback.)
//
// Channel order is the HDMI one, not the RGB one:
//   channel 0 = blue, channel 1 = green, channel 2 = red.
//
// rst_n is active low here; the primitive's RESET is active high.
// ============================================================================
module hdmi_ser_lane (
    input  wire       pclk,      // pixel clock domain (parallel load)
    input  wire       pclk_5x,   // 5 x pixel clock (serial shift)
    input  wire       rst,
    input  wire [9:0] d,
    output wire       p,         // differential pair, true and complement
    output wire       n
);

    wire serial;

    OSER10 u_oser (
        .Q     (serial),
        .D0    (d[0]),
        .D1    (d[1]),
        .D2    (d[2]),
        .D3    (d[3]),
        .D4    (d[4]),
        .D5    (d[5]),
        .D6    (d[6]),
        .D7    (d[7]),
        .D8    (d[8]),
        .D9    (d[9]),
        .PCLK  (pclk),
        .FCLK  (pclk_5x),
        .RESET (rst)
    );

    ELVDS_OBUF u_obuf (
        .O  (p),
        .OB (n),
        .I  (serial)
    );

endmodule


module hdmi_serializer (
    input  wire       pclk,
    input  wire       pclk_5x,
    input  wire       rst_n,
    input  wire [9:0] q0,        // TMDS channel 0 (blue)
    input  wire [9:0] q1,        // TMDS channel 1 (green)
    input  wire [9:0] q2,        // TMDS channel 2 (red)
    output wire       tmds_d0_p, tmds_d0_n,
    output wire       tmds_d1_p, tmds_d1_n,
    output wire       tmds_d2_p, tmds_d2_n,
    output wire       tmds_ck_p, tmds_ck_n
);

    wire rst = ~rst_n;

    // 1111100000, LSB first: five bit times high, five low, once per pixel.
    localparam [9:0] CLK_PATTERN = 10'b1111100000;

    hdmi_ser_lane u_lane0 (
        .pclk(pclk), .pclk_5x(pclk_5x), .rst(rst), .d(q0),
        .p(tmds_d0_p), .n(tmds_d0_n)
    );

    hdmi_ser_lane u_lane1 (
        .pclk(pclk), .pclk_5x(pclk_5x), .rst(rst), .d(q1),
        .p(tmds_d1_p), .n(tmds_d1_n)
    );

    hdmi_ser_lane u_lane2 (
        .pclk(pclk), .pclk_5x(pclk_5x), .rst(rst), .d(q2),
        .p(tmds_d2_p), .n(tmds_d2_n)
    );

    hdmi_ser_lane u_laneck (
        .pclk(pclk), .pclk_5x(pclk_5x), .rst(rst), .d(CLK_PATTERN),
        .p(tmds_ck_p), .n(tmds_ck_n)
    );

endmodule
