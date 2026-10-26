create_clock -name sys_clk -period 20.000 [get_ports {sys_clk}]
# All internal logic is clocked by sys_clk. HP_BCK is an output data signal.
# DAC output timing still needs board/implementation sign-off; this input clock
# constraint alone is not a complete interface timing constraint set.
