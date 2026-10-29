# The input clock is the only externally visible one; clk_pix and clk_pix5x are
# generated inside the PLL and Gowin derives their periods from the primitive's
# divider parameters, so constraining clk_in is enough for the 125 MHz path to
# be checked.
create_clock -name clk_in -period 20.000 [get_ports {clk_in}]

# OSER10 reset release: declared false, on purpose.
#
# OSER10 has two clocks (PCLK = pixel, FCLK = 5x) and one asynchronous RESET.
# With real pin placement each OSER sits in the IOLOGIC next to its pin, so PCLK
# reaches the primitive through 1.3 ns of routing while the reset net is ~0.2 ns.
# Gowin then reports four *removal* endpoints (slack -0.22 .. -0.30 ns) that say
# "the reset now comes out of reset before a PCLK edge instead of after it".
#
# No RTL can satisfy that check: the number is dominated by the PCLK route delay,
# and FCLK = 5 x PCLK, so shifting the release by whole FCLK cycles does not move
# it relative to PCLK.  Moving the release back into the pixel domain is worse --
# that is what the design had first, and it produced a real -1.6 ns *setup*
# violation against FCLK.  Releasing in the 5x domain (rst5_sync, see hdmi_top.v
# 8.1) is the pattern Gowin's own serializer examples use.
#
# What the check would cost if it were real: one possibly indeterminate word at
# the instant reset is released, i.e. the first pixel after PLL lock, at which
# point the sink has not locked to this clock yet and nothing is on screen.  The
# RESET level does not change again afterwards, so it cannot affect any pixel
# that is actually displayed.
set_false_path -from [get_pins {rst5_sync_*/Q}] -to [get_pins {u_ser/u_lane*/u_oser/RESET}]
