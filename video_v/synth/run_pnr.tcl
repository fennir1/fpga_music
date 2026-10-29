# hdmi_top place & route (run run_syn.tcl first)
#
#   C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe video_v/synth/run_pnr.tcl
#
# The .cst and .sdc are added by run_syn.tcl and travel with the project, so
# there is nothing to add here; this only reruns PnR after a synthesis.

set root "C:/Users/gzgz5/projects/fpga_music"

open_project "$root/video_v/synth/prj/hdmi_v/hdmi_v.gprj"
run pnr
run close
exit
