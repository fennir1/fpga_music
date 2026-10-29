`timescale 1ns/1ps
// ============================================================================
// pll_hdmi.v -- one PLL, two outputs: pixel clock and 5 x pixel clock.
//
// This instantiates Gowin's PLL primitive (the GW5A "PLL_ADV" hard block)
// directly instead of generating an IP wrapper, so the whole clock plan is
// visible in one place and version-controlled:
//
//   VCO      = clk_in * MDIV / IDIV
//   clk_pix  = VCO / ODIV_PIX
//   clk_pix5 = VCO / ODIV_SER      (must be exactly 5 x clk_pix)
//
// The 640x480@60 defaults: 50 MHz * 15 = 750 MHz VCO, /30 = 25.000 MHz pixel,
// /6 = 125.000 MHz serial.  That is 59.5 Hz instead of 60 Hz, which every
// monitor accepts (DVI/HDMI receivers lock to the line rate they measure, not
// to a 60.000 Hz assumption).
//
// The VCO has to land between 650 and 1300 MHz on this device (Gowin's PnR
// checks FCLKIN*FBDIV_SEL*(MDIV+MDIV_FRAC/8)/IDIV and warns otherwise), and
// that is what picks 15 rather than 10: 50 MHz * 10 = 500 MHz is below the
// floor.  Simulation never complains about it -- the behavioural PLL model
// just divides -- so the number has to be right by construction.
//
// For 800x600@60 (exact): IDIV 1, MDIV 16 (800 MHz VCO), ODIV_PIX 20 (40 MHz),
// ODIV_SER 4 (200 MHz).
//
// Every dynamic-control port of the primitive is tied off; only CLKOUT0,
// CLKOUT1 and LOCK are used.  CLKFB_SEL is INTERNAL, so the feedback is inside
// the block and CLKFB is unused.
// ============================================================================
module pll_hdmi #(
    parameter integer IDIV     = 1,     // 1 .. 64   input divider
    parameter integer MDIV     = 15,    // 2 .. 128  VCO multiplier
    parameter integer ODIV_PIX = 30,    // 1 .. 128  pixel clock divider
    parameter integer ODIV_SER = 6      // 1 .. 128  serial clock divider
)(
    input  wire clk_in,
    output wire clk_pix,
    output wire clk_pix5x,
    output wire locked
);

    PLL #(
        .FCLKIN            ("50.0"),
        .IDIV_SEL          (IDIV),
        .FBDIV_SEL         (1),
        .MDIV_SEL          (MDIV),
        .MDIV_FRAC_SEL     (0),
        .ODIV0_SEL         (ODIV_SER),
        .ODIV0_FRAC_SEL    (0),
        .ODIV1_SEL         (ODIV_PIX),
        .CLKOUT0_EN        ("TRUE"),
        .CLKOUT1_EN        ("TRUE"),
        .CLKOUT2_EN        ("FALSE"),
        .CLKOUT3_EN        ("FALSE"),
        .CLKOUT4_EN        ("FALSE"),
        .CLKOUT5_EN        ("FALSE"),
        .CLKOUT6_EN        ("FALSE"),
        .CLKFB_SEL         ("INTERNAL"),
        .DYN_IDIV_SEL      ("FALSE"),
        .DYN_FBDIV_SEL     ("FALSE"),
        .DYN_MDIV_SEL      ("FALSE"),
        .DYN_ODIV0_SEL     ("FALSE"),
        .DYN_ODIV1_SEL     ("FALSE"),
        .DYN_ODIV2_SEL     ("FALSE"),
        .DYN_ODIV3_SEL     ("FALSE"),
        .DYN_ODIV4_SEL     ("FALSE"),
        .DYN_ODIV5_SEL     ("FALSE"),
        .DYN_ODIV6_SEL     ("FALSE"),
        .DYN_DT0_SEL       ("FALSE"),
        .DYN_DT1_SEL       ("FALSE"),
        .DYN_DT2_SEL       ("FALSE"),
        .DYN_DT3_SEL       ("FALSE"),
        .DYN_ICP_SEL       ("FALSE"),
        .DYN_LPF_SEL       ("FALSE"),
        .DYN_PE0_SEL       ("FALSE"),
        .DYN_PE1_SEL       ("FALSE"),
        .DYN_PE2_SEL       ("FALSE"),
        .DYN_PE3_SEL       ("FALSE"),
        .DYN_PE4_SEL       ("FALSE"),
        .DYN_PE5_SEL       ("FALSE"),
        .DYN_PE6_SEL       ("FALSE"),
        .SSC_EN            ("FALSE")
    ) u_pll (
        .CLKOUT0           (clk_pix5x),
        .CLKOUT1           (clk_pix),
        .CLKOUT2           (),
        .CLKOUT3           (),
        .CLKOUT4           (),
        .CLKOUT5           (),
        .CLKOUT6           (),
        .CLKFBOUT          (),
        .LOCK              (locked),
        .CLKIN             (clk_in),
        .CLKFB             (1'b0),
        .ENCLK0            (1'b1),
        .ENCLK1            (1'b1),
        .ENCLK2            (1'b0),
        .ENCLK3            (1'b0),
        .ENCLK4            (1'b0),
        .ENCLK5            (1'b0),
        .ENCLK6            (1'b0),
        .FBDSEL            (6'd0),
        .IDSEL             (6'd0),
        .MDSEL             (7'd0),
        .MDSEL_FRAC        (3'd0),
        .ODSEL0            (7'd0),
        .ODSEL0_FRAC       (3'd0),
        .ODSEL1            (7'd0),
        .ODSEL2            (7'd0),
        .ODSEL3            (7'd0),
        .ODSEL4            (7'd0),
        .ODSEL5            (7'd0),
        .ODSEL6            (7'd0),
        .DT0               (4'd0),
        .DT1               (4'd0),
        .DT2               (4'd0),
        .DT3               (4'd0),
        .PSSEL             (3'd0),
        .PSDIR             (1'b0),
        .PSPULSE           (1'b0),
        .SSCPOL            (1'b0),
        .SSCON             (1'b0),
        .SSCMDSEL          (7'd0),
        .SSCMDSEL_FRAC     (3'd0),
        .ICPSEL            (6'd0),
        .LPFRES            (3'd0),
        .LPFCAP            (2'b00),
        .RESET             (1'b0),
        .PLLPWD            (1'b0),
        .RESET_I           (1'b0),
        .RESET_O           (1'b0)
    );

endmodule
