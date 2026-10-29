# touch_audio 只重跑布局布线（先跑过 run_syn.tcl）
#
#   C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe fpga_music/synth/run_pnr.tcl
#
# 改 .cst / .sdc 之后用这个，不用重新综合（省掉约 6 分钟）。
# 布局布线本身约 37 分钟，其中布线 29 分钟，全部花在 Routing Phase 2 上，
# 那一段期间工具不打任何进度，别以为它卡死了。
#
# 实测：placement 7m54s / routing 29m13s / peak memory 1879 MB。

set root "C:/Users/gzgz5/projects/fpga_music"

# create_project -dir 指向 prj/touch_audio，工具会在这下面再建一层同名目录，
# 所以真正的工程文件是 prj/touch_audio/touch_audio/touch_audio.gprj。
open_project "$root/fpga_music/synth/prj/touch_audio/touch_audio/touch_audio.gprj"

# 这两个选项不进 .gprj，open_project 之后必须重新设一次。
# 漏掉的后果是 U21 / T21 / Y21 / P19 / R19 被打回 CPU/SSPI 专用脚：
#   ERROR (PR2017): 'enc_a' cannot be placed ... dedicated pin (CPU/SSPI)
set_option -use_sspi_as_gpio 1
set_option -use_cpu_as_gpio 1

run pnr
run close
exit
