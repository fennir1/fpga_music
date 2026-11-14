# 跟弹模式重试布线：复用已综合好的网表，只换布局档位。
#   gw_sh synth/retry_pnr.tcl          -> place_option 4（默认）
#   gw_sh synth/retry_pnr.tcl 2        -> place_option 2
# 不跑 syn，所以 impl/gwsynthesis/project.vg 必须存在且是跟弹模式那版。
set here [file dirname [info script]]
if {[file pathtype $here] ne "absolute"} {set here "[pwd]/$here"}
set root [file dirname $here]

set po 4
if {[llength $argv] > 0} { set po [lindex $argv 0] }
puts "=== retry PnR with place_option = $po ==="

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

run pnr
run close
exit
