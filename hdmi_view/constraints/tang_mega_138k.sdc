// 注意：这个文件不参与整机构建，只作队友参考设计的原样记录。
// 整机实际用的是 fpga_music/src/touch_audio.sdc（下面这些例外已经并进去，
// 并删掉了指向已删模块的 gray_meta* / lock_meta* / por* 三条）。
// 改约束请改那份，改这里不会有任何效果。
create_clock -name sys_clk -period 20.000 -waveform {0 10} [get_ports {sys_clk}]
// PLL clocks are propagated by Gowin STA; verify native report frequencies.
// First synchronizer stages only. Related pixel/serial clocks must stay timed.
set_false_path -to [get_pins {gray_meta*/D}]
set_false_path -to [get_pins {lock_meta*/D}]
// POR is a static startup qualifier, not pixel-domain functional data.
set_false_path -from [get_pins {por*/Q}]
// Asynchronous input pins of the 4-stage serial reset synchronizers only.
// Their D/Q paths and the OSER10 RESET endpoints remain fully timed.
set_false_path -to [get_pins {*reset_pipe*/PRESET}]

// Asynchronous observer handshakes: only first D stages are cut.
set_false_path -to [get_pins {*ack_meta*/D}]
set_false_path -to [get_pins {*req_meta*/D}]
set_false_path -to [get_pins {*hb_meta*/D}]
// Stable mailbox payload held until frame-boundary ack. See INTEGRATION.md.
set_false_path -from [get_pins {*capture/published_stats*/Q}] -to [get_pins {*link/display_stats*/D}]
set_false_path -from [get_pins {*capture/published_bank*/Q}] -to [get_pins {*link/read_bank*/D}]

// FFT coefficients/results stay fixed until the frame-boundary acknowledgement.
set_false_path -from [get_pins {*fft/result*/Q}] -to [get_pins {*fft_heights*/D}]
// XY bitmap bank mailbox; single bit is stable across req/ack, not per-bit PCM sync.
set_false_path -from [get_pins {*xy_capture/published_bank*/Q}] -to [get_pins {*xy_link/read_bank*/D}]
