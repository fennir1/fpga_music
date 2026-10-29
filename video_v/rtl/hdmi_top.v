`timescale 1ns/1ps
// ============================================================================
// hdmi_top.v -- the whole HDMI transmitter, from the 50 MHz board clock to the
// four differential pairs.
//
//   clk_in (50 MHz)
//     -> pll_hdmi ............ clk_pix (25 MHz), clk_pix5x (125 MHz), locked
//     -> video_timing ........ x, y, de, hsync, vsync
//     -> content module ...... r, g, b   (swap this one module for the
//                                         spectrum / waveform / Lissajous
//                                         pictures; the contract is
//                                         combinational (x,y,de)->(r,g,b))
//     -> 3 x tmds_encoder ..... one per colour component
//     -> hdmi_serializer ...... 4 differential pairs
//
// Notes that matter:
//
//   * Colour components go to the HDMI channel numbers, not the RGB order:
//     red -> channel 2, green -> channel 1, blue -> channel 0.
//   * The sync polarities are active high here, which is not the usual choice
//     for 640x480: DVI has no sync wires, so the monitor rebuilds HSync/VSync
//     from the four control symbols, and a symbol can only say "sync
//     asserted" or "sync idle".  Encoding an idle-high sync would therefore
//     send c = 11 through the whole porch and one 96-pixel c = 10 run, which a
//     receiver reads as a mis-positioned sync.  Nothing else in this design
//     sees these two wires (there is no VGA pin), so the level parameters are
//     free to be the ones the control encoding needs.  If a VGA/LCD path is
//     ever added it must invert them separately.
//   * tmds_encoder's control input carries {vsync, hsync} in its low two bits
//     (c[0] = hsync, c[1] = vsync) and its own de, so the one-clock output
//     register keeps the control period aligned with the pixels around it.
//   * Reset comes from the PLL: while locked is low the pixel domain is held,
//     and the release is synchronised so no flop leaves reset on a different
//     edge than the rest.
//
// Timing parameters default to 640x480@60 (800 x 525, 25.000 MHz -> 59.5 Hz).
// For 800x600@60 override both the raster parameters and the PLL dividers:
//   H_ACTIVE 800, H_FRONT 40, H_SYNC 128, H_BACK 88,
//   V_ACTIVE 600, V_FRONT 1,  V_SYNC 4,   V_BACK 23,
//   IDIV 1, MDIV 16, ODIV_PIX 20, ODIV_SER 4   (800 MHz VCO)
// ============================================================================
module hdmi_top #(
    // raster
    parameter integer H_ACTIVE    = 640,
    parameter integer H_FRONT     = 16,
    parameter integer H_SYNC      = 96,
    parameter integer H_BACK      = 48,
    parameter integer V_ACTIVE    = 480,
    parameter integer V_FRONT     = 10,
    parameter integer V_SYNC      = 2,
    parameter integer V_BACK      = 33,
    parameter         HSYNC_LEVEL = 1'b1,   // sync asserted = 1 (see note above)
    parameter         VSYNC_LEVEL = 1'b1,
    // PLL: 50 MHz * MDIV / IDIV = VCO (650 .. 1300 MHz), then VCO / ODIV
    parameter integer IDIV        = 1,
    parameter integer MDIV        = 15,
    parameter integer ODIV_PIX    = 30,
    parameter integer ODIV_SER    = 6
)(
    input  wire clk_in,
    output wire tmds_d0_p, tmds_d0_n,
    output wire tmds_d1_p, tmds_d1_n,
    output wire tmds_d2_p, tmds_d2_n,
    output wire tmds_ck_p, tmds_ck_n
);

    // ------------------------------------------------------------------
    // Clocks and reset
    // ------------------------------------------------------------------
    wire clk_pix, clk_pix5x, locked;

    pll_hdmi #(
        .IDIV(IDIV), .MDIV(MDIV),
        .ODIV_PIX(ODIV_PIX), .ODIV_SER(ODIV_SER)
    ) u_pll (
        .clk_in   (clk_in),
        .clk_pix  (clk_pix),
        .clk_pix5x(clk_pix5x),
        .locked   (locked)
    );

    // Asynchronous while the PLL is out of lock, released synchronously.
    reg [1:0] rst_sync;
    always @(posedge clk_pix or negedge locked) begin
        if (!locked) rst_sync <= 2'b00;
        else         rst_sync <= {rst_sync[0], 1'b1};
    end

    wire rst_n = rst_sync[1];

    // Same shape for the serial domain.  The OSER10's RESET input is sampled
    // by the 5 x clock, so releasing it from a 25 MHz flop is a real setup
    // path (measured at -1.6 ns) as well as a race on which lane releases
    // first.  Releasing it on clk_pix5x makes it a same-domain path.
    reg [1:0] rst5_sync;
    always @(posedge clk_pix5x or negedge locked) begin
        if (!locked) rst5_sync <= 2'b00;
        else         rst5_sync <= {rst5_sync[0], 1'b1};
    end

    wire rst_n_ser = rst5_sync[1];

    // ------------------------------------------------------------------
    // Raster
    // ------------------------------------------------------------------
    wire [11:0] x, y;
    wire        de, hsync, vsync, frame_start, line_start;

    video_timing #(
        .H_ACTIVE(H_ACTIVE), .H_FRONT(H_FRONT), .H_SYNC(H_SYNC), .H_BACK(H_BACK),
        .V_ACTIVE(V_ACTIVE), .V_FRONT(V_FRONT), .V_SYNC(V_SYNC), .V_BACK(V_BACK),
        .HSYNC_LEVEL(HSYNC_LEVEL), .VSYNC_LEVEL(VSYNC_LEVEL)
    ) u_timing (
        .clk(clk_pix), .rst_n(rst_n),
        .x(x), .y(y), .de(de),
        .hsync(hsync), .vsync(vsync),
        .frame_start(frame_start), .line_start(line_start)
    );

    // ------------------------------------------------------------------
    // Content
    // ------------------------------------------------------------------
    wire [7:0] r, g, b;

    video_pattern #(
        .H_ACTIVE(H_ACTIVE), .V_ACTIVE(V_ACTIVE)
    ) u_content (
        .x(x), .y(y), .de(de),
        .r(r), .g(g), .b(b)
    );

    // ------------------------------------------------------------------
    // TMDS encode: channel 0 = blue, 1 = green, 2 = red
    // ------------------------------------------------------------------
    wire [1:0] c = {vsync, hsync};

    wire [9:0] q0, q1, q2;

    tmds_encoder u_enc_blue (
        .clk(clk_pix), .rst_n(rst_n),
        .d(b), .c(c), .de(de), .q(q0)
    );

    tmds_encoder u_enc_green (
        .clk(clk_pix), .rst_n(rst_n),
        .d(g), .c(c), .de(de), .q(q1)
    );

    tmds_encoder u_enc_red (
        .clk(clk_pix), .rst_n(rst_n),
        .d(r), .c(c), .de(de), .q(q2)
    );

    // ------------------------------------------------------------------
    // Serialise
    // ------------------------------------------------------------------
    hdmi_serializer u_ser (
        .pclk     (clk_pix),
        .pclk_5x  (clk_pix5x),
        .rst_n    (rst_n_ser),
        .q0(q0), .q1(q1), .q2(q2),
        .tmds_d0_p(tmds_d0_p), .tmds_d0_n(tmds_d0_n),
        .tmds_d1_p(tmds_d1_p), .tmds_d1_n(tmds_d1_n),
        .tmds_d2_p(tmds_d2_p), .tmds_d2_n(tmds_d2_n),
        .tmds_ck_p(tmds_ck_p), .tmds_ck_n(tmds_ck_n)
    );

endmodule
