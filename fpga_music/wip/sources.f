// touch_audio 整机综合文件清单（路径相对 fpga_music/src/）
// 改完这个文件后跑： sh fpga_music/synth/gen_run_syn.sh
// 只列综合真正用到的文件；仓库根目录和 fx_v2/、hdmi_view/ 里是旧副本，别加进来，否则模块重名。
//
// !! 这个文件现在放在 fpga_music/wip/，不在 src/ 里 !!
// 上游 7d7b43d 把 src/sources.f 删了，队友要把 src/ 留给"确定好的代码"，
// 所以这份清单连同 lcd/ 一起挪到 wip/。路径仍然按"将来放回 src/ 时"的写法。
// 合并办法：把本文件复制成 fpga_music/src/sources.f，再把 lcd/ 搬进 src/lcd/，
// 音序器那三个文件等 top.v 接好之后也加进来，然后跑 synth/gen_run_syn.sh。
top.v
controls/mpr121_ctrl.v
i2c_master.v
touch_note_mapper.v
controls/button_event.v
octave_control.v
adc/adc15_bank2.v
adc/adc15_scan.v
adc/adc15_process.v
velocity_bank.v
slider_controls.v
music_voice_allocator.v
controls/timbre_control.v
controls/volume_control.v
note_to_freq_word.v
bend_freq_word.v
poly_voice_square.v
timbre_presets.v
instrument_voice_shared.v
adsr_envelope.v
sine_rom.v
audio_vibrato.v
quadrature_input.v
fx/delay_line_li.v
fx/fx_wet_control.v
fx/allpass_diff.v
fx/audio_reverb_fdn.v
fx/audio_delay_v2.v
fx/audio_chorus_v2.v
fx/effect_control_v2.v
fx/audio_effects_v2.v
hdmi/hdmi_view.v
hdmi/hdmi_pll.v
hdmi/video_timing.v
hdmi/audio_visualizer.v
hdmi/audio_scope_capture.v
hdmi/audio_scope_ram.v
hdmi/audio_scope_link.v
hdmi/fft_spectrum.v
hdmi/fft_hann_rom.v
hdmi/fft_twiddle_rom.v
hdmi/fft_work_ram.v
hdmi/xy_trace_capture.v
hdmi/xy_trace_ram.v
hdmi/visualizer_render.v
hdmi/vendor/dvi_tx_top.v
hdmi/vendor/dvi_tx_tmds_enc.v
hdmi/vendor/dvi_tx_tmds_phy.v
hdmi/vendor/dvi_tx_clk_drv.v
audio_gain_stereo.v
music_pt8211_tx_stereo.v
status_rgb.v
music_status_report.v
uart_tx.v
note_velocity_capture.v
input_filter.v
// ---- LCD 状态屏（ST7789，240x320，4 线 SPI）----
lcd/lcd_spi_tx.v
lcd/st7789_init_rom.v
lcd/st7789_driver.v
lcd/lcd_font8x8.v
lcd/lcd_status.v
