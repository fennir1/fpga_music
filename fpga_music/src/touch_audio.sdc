# ============================================================================
# touch_audio 整机时序约束（音频 + HDMI 显示）
#
# 只有一个外部时钟：V22 的 50 MHz。视频的 51.25 MHz 像素时钟和 256.25 MHz
# 串行时钟由 hdmi_pll 这个 PLL 原语分出来，Gowin STA 会从原语参数自动推出
# 它们的周期，所以这里不必（也不能）再 create_clock 一遍。
#
# 下半部分的 set_false_path 来自队友的 HDM03 参考设计，这是它们做 0/0 违规
# 的那一套。删掉了三条指向已删模块的例外：
#   gray_meta*  只有 hdmi_visual_top.v 里有，我们不例化它
#   lock_meta*  同上
#   por*        原指显示模块的 POR 计数器。我们的 top 有 por_count，
#               这条通配会把 "&por_count" 这条真实路径也切掉，所以必须去掉
# ============================================================================
create_clock -name sys_clk -period 20.000 [get_ports {sys_clk}]
# 50 MHz 单时钟，HP_BCK/HP_WS/HP_DIN 是输出数据信号，不做输入约束。
# PT8211 的输出时序仍需要示波器确认，这条 create_clock 不是完整的接口约束。

# 异步输入的第一级同步器。相关的像素/串行时钟必须保持被约束。
set_false_path -to [get_pins {*reset_pipe*/PRESET}]

# hdmi_view 的异步复位释放。pix_async_n = sys_rst_n && pll_lock 跨到像素域，
# 它的"释放"边沿相对 pixel_clk 本来就是异步的——这是有意为之，不是疏忽。
#
# 第一次跑 PnR 报的就是这四条 recovery（-2.295 / -1.926 ns）：
#   reset_sync_1_s0/Q -> u_hdmi/pix_release_*/CLEAR   sys_clk -> CLKOUT0
# 它只影响释放那一瞬间 pix_release[0] 的取值，而 pix_release 是 4 级移位，
# 后三级会在 1/2/3 拍之后把它滤干净，pix_rst_n = &pix_release 出来一定是干净的。
# 那个时候 PLL 刚锁定、显示器还没同步，屏幕上没有任何像素依赖它。
#
# 同一个理由写在 video_v/synth/hdmi_top.sdc 里，那边豁免的是 rst5_sync_*。
set_false_path -to [get_pins {*pix_release*/CLEAR}]
set_false_path -to [get_pins {*observer_release*/CLEAR}]

# 跨域 observer 握手：只切第一级 D 端。
set_false_path -to [get_pins {*ack_meta*/D}]
set_false_path -to [get_pins {*req_meta*/D}]
set_false_path -to [get_pins {*hb_meta*/D}]

# 帧边界 ack 之前保持不变的邮箱载荷，见队友的 INTEGRATION.md。
set_false_path -from [get_pins {*capture/published_stats*/Q}] -to [get_pins {*link/display_stats*/D}]
set_false_path -from [get_pins {*capture/published_bank*/Q}] -to [get_pins {*link/read_bank*/D}]

# FFT 系数/结果在帧边界 ack 之前不变。
set_false_path -from [get_pins {*fft/result*/Q}] -to [get_pins {*fft_heights*/D}]

# XY 位图体邮箱；单个 bit 在 req/ack 期间稳定，不是逐位 PCM 同步。
set_false_path -from [get_pins {*xy_capture/published_bank*/Q}] -to [get_pins {*xy_link/read_bank*/D}]
