create_clock -name sys_clk -period 20.000 [get_ports {sys_clk}]
# All internal logic is clocked by sys_clk. HP_BCK is an output data signal.
# DAC output timing still needs board/implementation sign-off; this input clock
# constraint alone is not a complete interface timing constraint set.
set_false_path -to [get_pins {*reset_pipe*/PRESET}]
set_false_path -to [get_pins {*pix_release*/CLEAR}]
set_false_path -to [get_pins {*observer_release*/CLEAR}]
set_false_path -to [get_pins {*ack_meta*/D}]
set_false_path -to [get_pins {*req_meta*/D}]
set_false_path -to [get_pins {*hb_meta*/D}]
set_false_path -from [get_pins {*capture/published_stats*/Q}] -to [get_pins {*link/display_stats*/D}]
set_false_path -from [get_pins {*capture/published_bank*/Q}] -to [get_pins {*link/read_bank*/D}]
set_false_path -from [get_pins {*fft/result*/Q}] -to [get_pins {*fft_heights*/D}]
set_false_path -from [get_pins {*xy_capture/published_bank*/Q}] -to [get_pins {*xy_link/read_bank*/D}]
