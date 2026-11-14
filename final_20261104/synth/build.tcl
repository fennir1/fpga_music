# final_20261104 工程 headless 构建（官方提交代码 + 延迟测量）
#
#   C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe synth/build.tcl syn   只综合
#   C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe synth/build.tcl pnr   只布局布线
#   C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe synth/build.tcl       综合 + 布局布线
#
# 实测（fpga_music 同规模工程）：综合约 6 分钟，布局布线约 37 分钟，
# 其中布线 29 分钟全花在 Routing Phase 2，那一段工具不打任何进度，别以为卡死。
#
# PnR 选项按官方包 impl/pnr/cmd.do 抄的，.gprj 里没有存这些选项，
# 不显式设置会退回默认值，时序结果会不一样。

set here [file dirname [info script]]
if {[file pathtype $here] ne "absolute"} {set here "[pwd]/$here"}
set root [file dirname $here]

open_project "$root/fpga_project_1.gprj"

set_option -top_module top
set_option -verilog_std v2001
set_option -global_freq 50.000
# U21/P19/R19 与 SSPI/CPU 复用，这两个选项不写进 .gprj，每次 open_project 都要重设。
set_option -use_sspi_as_gpio 1
set_option -use_cpu_as_gpio 1
# 与官方 cmd.do 对齐。注意 cmd.do 里的 -correct_hold / -ireg_not_in_iob /
# -oreg_not_in_iob / -ioreg_not_in_iob / -cst_error / -timing / -tr 是 pnr 引擎
# 自己的命令行开关，不是 set_option 的名字，在这里设会报 unknown option。
set_option -place_option 3
set_option -route_option 2
set_option -retiming_resource none
set_option -clock_route_order 0
set_option -route_maxfan 23
set_option -enable_dsrm 0
set_option -convert_sdp32_36_to_sdp16_18 1

if {[llength $argv]==0 || [lindex $argv 0] ne "pnr"} {run syn}
if {[llength $argv]==0 || [lindex $argv 0] ne "syn"} {run pnr}
run close
exit
