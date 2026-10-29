// Source manifest for the integrated stereo top.
// Run from this directory (fpga_music/fpga_music/src):
//   iverilog -g2005 -s top -o top.vvp -f sources.f
//
// fx_v2 lives two levels above this directory in the repository.
top.v
../../octave_control.v
mpr121_ctrl.v
i2c_master.v
touch_note_mapper.v
music_voice_allocator.v
note_to_freq_word.v
bend_freq_word.v
poly_voice_square.v
instrument_voice_shared.v
timbre_presets.v
adsr_envelope.v
sine_rom.v
ambient/distance_trigger.v
ambient/ambient_voice.v
audio_vibrato.v
quadrature_input.v
controls/volume_control.v
controls/button_event.v
input_filter.v
controls/timbre_control.v
controls/performance_controls.v
../../note_velocity_capture.v
controls/velocity_bank.v
audio_gain_stereo.v
music_pt8211_tx_stereo.v
status_rgb.v
music_status_report.v
uart_tx.v
../../fx_v2/rtl/delay_line_li.v
../../fx_v2/rtl/fx_wet_control.v
../../fx_v2/rtl/allpass_diff.v
../../fx_v2/rtl/audio_reverb_fdn.v
../../fx_v2/rtl/audio_delay_v2.v
../../fx_v2/rtl/audio_chorus_v2.v
../../fx_v2/rtl/effect_control_v2.v
../../fx_v2/rtl/audio_effects_v2.v

// HDMI 频谱/波形/XY 显示（来自队友 HDM03，只取显示链路，不含演示音源和自检 DAC）
../../hdmi_view/src/hdmi_view.v
../../hdmi_view/src/hdmi_pll.v
../../hdmi_view/src/video_timing.v
../../hdmi_view/src/audio_visualizer.v
../../hdmi_view/src/audio_scope_capture.v
../../hdmi_view/src/audio_scope_ram.v
../../hdmi_view/src/audio_scope_link.v
../../hdmi_view/src/fft_spectrum.v
../../hdmi_view/src/fft_hann_rom.v
../../hdmi_view/src/fft_twiddle_rom.v
../../hdmi_view/src/fft_work_ram.v
../../hdmi_view/src/xy_trace_capture.v
../../hdmi_view/src/xy_trace_ram.v
../../hdmi_view/src/visualizer_render.v
../../hdmi_view/src/vendor/dvi_tx_top.v
../../hdmi_view/src/vendor/dvi_tx_tmds_enc.v
../../hdmi_view/src/vendor/dvi_tx_tmds_phy.v
../../hdmi_view/src/vendor/dvi_tx_clk_drv.v
