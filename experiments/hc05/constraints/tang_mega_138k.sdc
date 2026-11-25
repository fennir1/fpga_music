create_clock -name sys_clk -period 20.000 [get_ports {sys_clk}]
# Only asynchronous input to first synchronizer is excluded; internal stages stay timed.
set_false_path -from [get_ports {bt_rx}]
