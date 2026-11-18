create_clock -name sys_clk -period 20.000 [get_ports {sys_clk}]

# Only the new FFT PLL output is 100 MHz. Do not change the external 50 MHz clock.
create_generated_clock -name fft_clk -source [get_ports {sys_clk}] -multiply_by 2 [get_pins {*u_fft_pll/PLL_inst/CLKOUT0}]

# Existing asynchronous reset pins of reset-release synchronizers.
# Do not cut downstream functional register reset paths globally.
set_false_path -to [get_pins {*reset_pipe*/PRESET}]
set_false_path -to [get_pins {*pix_release*/CLEAR}]
set_false_path -to [get_pins {*observer_release*/CLEAR}]
set_false_path -to [get_pins {*fft_release*/CLEAR}]

# Existing CDC first-stage D pins. These patterns ALSO cover the new
# u_guide_link/req_meta and u_guide_link/ack_meta registers in hdmi_state_link.
# req_sync / ack_sync and downstream logic remain timed normally.
set_false_path -to [get_pins {*ack_meta*/D}]
set_false_path -to [get_pins {*req_meta*/D}]
set_false_path -to [get_pins {*hb_meta*/D}]

# Existing held payloads: scope bank and XY bank.
# Source logic is clocked by sys_clk; exceptions end at the named D pins.
set_false_path -from [get_clocks {sys_clk}] -to [get_pins {*link/read_bank*/D}]
set_false_path -from [get_clocks {sys_clk}] -to [get_pins {*xy_link/read_bank*/D}]

# Former HDMI key is now SHIFT (same F19 pin).
# Cut only the new button filter first synchronizer D; keep later stages timed.
set_false_path -to [get_pins {*u_shift_button/u_filter/meta*/D}]


# Bundled FFT sample payload: held from request through acknowledgement.
# Two request synchronizer flops PLUS a settle cycle precede destination capture.
# Keep these DATA paths bounded; do not false-path them or group whole clocks async.
set_max_delay -from [get_clocks {sys_clk}] -to [get_pins {*u_fft_samples/fft_sample*/D}] 20.000
# This mailbox does NOT sample the bus on coincident launch/capture edges:
# capture is enabled only after req_meta, req_sync and a settle cycle.
# Hold-only exception; the 20 ns maximum DATA delay above remains checked.
set_false_path -from [get_clocks {sys_clk}] -to [get_pins {*u_fft_samples/fft_sample*/D}] -hold

# Complete FFT result is held through pixel-frame commit and returned ack.
# Destination capture follows two synchronizer flops and a settle cycle.
set_max_delay -from [get_clocks {fft_clk}] -to [get_pins {*u_fft_results/result_hold*/D}] 30.000
# Same held-payload protocol in the reverse direction. Do not remove -hold.
set_false_path -from [get_clocks {fft_clk}] -to [get_pins {*u_fft_results/result_hold*/D}] -hold

set_max_delay -from [get_clocks {sys_clk}] -to [get_pins {*u_fft_samples/fft_meta*/D}] 20.000
set_false_path -from [get_clocks {sys_clk}] -to [get_pins {*u_fft_samples/fft_meta*/D}] -hold

