#!/bin/sh
# Regenerate run_syn.tcl's add_file list from src/sources.f.
#
#   sh fpga_music/synth/gen_run_syn.sh
#
# sources.f stays the single source of truth for "what is in this design";
# this script only rewrites the add_file lines between the header and footer.
# Run it after adding or renaming any RTL file.
set -e

ROOT="C:/Users/gzgz5/projects/fpga_music"
SRC=/c/Users/gzgz5/projects/fpga_music/fpga_music/src
OUT=/c/Users/gzgz5/projects/fpga_music/fpga_music/synth/run_syn.tcl
TMP="$OUT.tmp"

cat > "$TMP" <<'HEADER'
# touch_audio 整机综合 + PnR（含 HDMI 显示），headless 跑法：
#
#   C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe fpga_music/synth/run_syn.tcl
#
# 文件清单从 src/sources.f 生成，改名/加文件请改 sources.f 后重跑
# synth/gen_run_syn.sh，不要直接手改下面的 add_file。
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

HEADER

cd "$SRC"
grep -v '^[[:space:]]*//' sources.f | grep -v '^[[:space:]]*$' | while read -r f; do
    abs=$(realpath "$f")
    win=$(printf '%s' "$abs" | sed 's|^/c/|C:/|')
    echo "add_file \"$win\""
done >> "$TMP"

cat >> "$TMP" <<'FOOTER'

add_file "$root/fpga_music/src/touch_audio.cst"
add_file "$root/fpga_music/src/touch_audio.sdc"

run syn
run pnr
run close
exit
FOOTER

mv "$TMP" "$OUT"
echo "wrote $OUT ($(grep -c '^add_file' "$OUT") files)"
