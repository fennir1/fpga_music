#!/bin/sh
# 编译并跑 tb_view_integration：整机显示链路的集成测试。
#
#   sh hdmi_view/sim/run_integration.sh            # 前台跑，约 25 分钟
#   sh hdmi_view/sim/run_integration.sh > log 2>&1 &
#
# 用的是 Icarus 加 video_v 里那份 Gowin 原语行为模型（PLL / OSER10 / ELVDS）。
# PLL 模型要 ~50 us 才锁定，锁定前不输出时钟，所以测试台先等 60 us。
set -e

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=/c/Users/gzgz5/projects/fpga_music
SRC=$ROOT/hdmi_view/src
PRIM=$ROOT/video_v/sim/build/prim_gw5a_iv.v
IVERC=/c/iverilog/bin/iverilog
VVP=/c/iverilog/bin/vvp.exe
OUT=${1:-/tmp/tb_int.vvp}

cd "$HERE"

"$IVERC" -g2012 -s tb_view_integration -o "$OUT" \
    tb_view_integration.sv \
    "$SRC/hdmi_view.v" \
    "$SRC/hdmi_pll.v" \
    "$SRC/video_timing.v" \
    "$SRC/audio_visualizer.v" \
    "$SRC/audio_scope_capture.v" \
    "$SRC/audio_scope_ram.v" \
    "$SRC/audio_scope_link.v" \
    "$SRC/fft_spectrum.v" \
    "$SRC/fft_hann_rom.v" \
    "$SRC/fft_twiddle_rom.v" \
    "$SRC/fft_work_ram.v" \
    "$SRC/xy_trace_capture.v" \
    "$SRC/xy_trace_ram.v" \
    "$SRC/visualizer_render.v" \
    "$SRC/vendor/dvi_tx_top.v" \
    "$SRC/vendor/dvi_tx_tmds_enc.v" \
    "$SRC/vendor/dvi_tx_tmds_phy.v" \
    "$SRC/vendor/dvi_tx_clk_drv.v" \
    "$PRIM"

exec "$VVP" "$OUT"
