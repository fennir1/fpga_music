# touch_audio 整机综合 + PnR（含 HDMI 显示），headless 跑法：
#
#   C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe fpga_music/synth/run_syn.tcl
#
# 上游 7d7b43d 删掉了 src/sources.f，所以下面的 add_file 现在是手写维护的；
# 谁把 sources.f 放回 src/ 之后，改文件清单请重跑 synth/gen_run_syn.sh，
# 不要再手改下面的 add_file。
#
# 音序器和 LCD 那五个文件不在这个列表里：它们还没并入 src/，
# 暂时放在 fpga_music/wip/，等整体搬进 src 之后再补回来。
#
# 两个 PnR 选项不能少：U21/P19/R19 与 SSPI/CPU 复用，不打开会报
# "dedicated pin (CPU/SSPI)" 布局错误。注意这两个选项不写进 .gprj，
# run_pnr.tcl 里 open_project 之后也得重新设一遍。

set root "C:/Users/gzgz5/projects/fpga_music"
set prjdir "$root/fpga_music/synth/prj/touch_audio"

create_project -name touch_audio -dir $prjdir -pn GW5AST-LV138PG484AC1/I0 -device_version B -force

set_option -top_module top
set_option -verilog_std v2001
set_option -global_freq 50
set_option -print_all_synthesis_warning 1
set_option -use_sspi_as_gpio 1
set_option -use_cpu_as_gpio 1

add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/top.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/controls/mpr121_ctrl.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/i2c_master.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/touch_note_mapper.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/controls/button_event.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/octave_control.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/adc/adc15_bank2.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/adc/adc15_scan.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/adc/adc15_process.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/velocity_bank.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/slider_controls.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/music_voice_allocator.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/controls/timbre_control.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/controls/volume_control.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/note_to_freq_word.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/bend_freq_word.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/poly_voice_square.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/timbre_presets.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/instrument_voice_shared.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/adsr_envelope.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/sine_rom.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/audio_vibrato.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/quadrature_input.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/fx/delay_line_li.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/fx/fx_wet_control.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/fx/allpass_diff.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/fx/audio_reverb_fdn.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/fx/audio_delay_v2.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/fx/audio_chorus_v2.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/fx/effect_control_v2.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/fx/audio_effects_v2.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/hdmi_view.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/hdmi_pll.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/video_timing.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/audio_visualizer.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/audio_scope_capture.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/audio_scope_ram.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/audio_scope_link.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/fft_spectrum.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/fft_hann_rom.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/fft_twiddle_rom.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/fft_work_ram.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/xy_trace_capture.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/xy_trace_ram.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/visualizer_render.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/vendor/dvi_tx_top.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/vendor/dvi_tx_tmds_enc.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/vendor/dvi_tx_tmds_phy.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/hdmi/vendor/dvi_tx_clk_drv.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/audio_gain_stereo.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/music_pt8211_tx_stereo.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/status_rgb.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/music_status_report.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/uart_tx.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/note_velocity_capture.v"
add_file "C:/Users/gzgz5/projects/fpga_music/fpga_music/src/input_filter.v"

add_file "$root/fpga_music/src/touch_audio.cst"
add_file "$root/fpga_music/src/touch_audio.sdc"

add_file "$root/fpga_music/wip/test_mode/test_mode_control.v"

run syn
run pnr
run close
exit
