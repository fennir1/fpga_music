create_clock -name sys_clk -period 20.000 [get_ports {sys_clk}]
# Raw asynchronous input-to-output route, not a synchronous UART receiver.
# Constrain its physical propagation to <=20ns; do NOT false-path this route.
set_max_delay 20.000 -from [get_ports {hc05_rx}] -to [get_ports {hc05_tx}]
