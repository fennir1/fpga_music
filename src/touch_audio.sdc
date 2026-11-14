create_clock -name sys_clk -period 20.000 [get_ports {sys_clk}]

# Existing asynchronous reset pins of reset-release synchronizers.
# Do not cut downstream functional register reset paths globally.
set_false_path -to [get_pins {*reset_pipe*/PRESET}]
set_false_path -to [get_pins {*pix_release*/CLEAR}]
set_false_path -to [get_pins {*observer_release*/CLEAR}]

# Existing CDC first-stage D pins. These patterns ALSO cover the new
# u_guide_link/req_meta and u_guide_link/ack_meta registers in hdmi_state_link.
# req_sync / ack_sync and downstream logic remain timed normally.
set_false_path -to [get_pins {*ack_meta*/D}]
set_false_path -to [get_pins {*req_meta*/D}]
set_false_path -to [get_pins {*hb_meta*/D}]

# Existing held payloads: scope bank, FFT heights, and XY bank.
# Source logic is clocked by sys_clk; exceptions end at the named D pins.
set_false_path -from [get_clocks {sys_clk}] -to [get_pins {*link/read_bank*/D}]
set_false_path -from [get_clocks {sys_clk}] -to [get_pins {*fft_heights*/D}]
set_false_path -from [get_clocks {sys_clk}] -to [get_pins {*xy_link/read_bank*/D}]

# New independent HDMI screen button: button_hdmi_s, F19.
# Cut only its first-stage input; debounce and the second stage remain timed.
set_false_path -to [get_pins {*u_screen_button/button_meta*/D}]

