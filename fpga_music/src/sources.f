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
