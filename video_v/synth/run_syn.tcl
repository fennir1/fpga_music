# hdmi_top synthesis (Gowin, headless)
#
#   C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe video_v/synth/run_syn.tcl
#
# The point of running synthesis on the real toolchain is that pll_hdmi.v,
# hdmi_serializer.v and the TMDS buffers are hand-written primitive
# instantiations.  Icarus only proves they behave; only GowinSynthesis proves
# the primitive names, parameters and port lists are the ones the device has.
# It also answers the resource question and, after PnR, whether 125 MHz closes.

set root   "C:/Users/gzgz5/projects/fpga_music"
set prjdir "$root/video_v/synth/prj"

create_project -name hdmi_v -dir $prjdir -pn GW5AST-LV138PG484AC1/I0 -device_version B -force

set_option -top_module hdmi_top
set_option -verilog_std v2001
set_option -global_freq 50
set_option -print_all_synthesis_warning 1

add_file "$root/video_v/rtl/hdmi_top.v"
add_file "$root/video_v/rtl/pll_hdmi.v"
add_file "$root/video_v/rtl/video_timing.v"
add_file "$root/video_v/rtl/video_pattern.v"
add_file "$root/video_v/rtl/tmds_encoder.v"
add_file "$root/video_v/rtl/hdmi_serializer.v"
add_file "$root/video_v/synth/hdmi_top.cst"
add_file "$root/video_v/synth/hdmi_top.sdc"

run syn
run close
exit
