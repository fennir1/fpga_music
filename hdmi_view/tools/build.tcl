set root [file normalize [file join [file dirname [info script]] ..]]
file mkdir [file join $root build B]
cd [file join $root build B]
set_device -device_version B GW5AST-LV138PG484AC1/I0
add_file [file join $root src audio_scope_capture.v]
add_file [file join $root src audio_scope_link.v]
add_file [file join $root src audio_scope_ram.v]
add_file [file join $root src audio_visualizer.v]
add_file [file join $root src fft_hann_rom.v]
add_file [file join $root src fft_spectrum.v]
add_file [file join $root src fft_twiddle_rom.v]
add_file [file join $root src fft_work_ram.v]
add_file [file join $root src hdmi_pll.v]
add_file [file join $root src hdmi_report.v]
add_file [file join $root src hdmi_visual_top.v]
add_file [file join $root src pcm_delay32.v]
add_file [file join $root src pt8211_scope_tx.v]
add_file [file join $root src scope_demo_source.v]
add_file [file join $root src scope_sine_rom.v]
add_file [file join $root src status_rgb.v]
add_file [file join $root src uart_tx.v]
add_file [file join $root src vendor dvi_tx_clk_drv.v]
add_file [file join $root src vendor dvi_tx_tmds_enc.v]
add_file [file join $root src vendor dvi_tx_tmds_phy.v]
add_file [file join $root src vendor dvi_tx_top.v]
add_file [file join $root src video_timing.v]
add_file [file join $root src visualizer_render.v]
add_file [file join $root src xy_trace_capture.v]
add_file [file join $root src xy_trace_ram.v]
add_file [file join $root constraints tang_mega_138k.cst]
add_file [file join $root constraints tang_mega_138k.sdc]
set_option -top_module hdmi_visual_top
set_option -output_base_name hdmi_v03_B
run all
puts "HDM03_NATIVE_RUN_ALL_RETURNED"
flush stdout
exit 0
