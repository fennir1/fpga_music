# 只跑布局，用来看不同 place_option 的摆法差异。
# 用法：gw_sh synth/place_probe.tcl <place_option>
# 复用 impl/gwsynthesis/project.vg，不重新综合。
set here [file dirname [info script]]
if {[file pathtype $here] ne "absolute"} {set here "[pwd]/$here"}
set root [file dirname $here]

set po 2
if {[llength $argv] > 0} { set po [lindex $argv 0] }
puts "=== place_option = $po ==="

open_project "$root/fpga_project_1.gprj"
set_option -top_module top
set_option -verilog_std v2001
set_option -global_freq 50.000
set_option -use_sspi_as_gpio 1
set_option -use_cpu_as_gpio 1
set_option -place_option $po
set_option -route_option 2
set_option -retiming_resource none
set_option -clock_route_order 0
set_option -route_maxfan 23
set_option -enable_dsrm 0
set_option -convert_sdp32_36_to_sdp16_18 1

run place
run close
exit
