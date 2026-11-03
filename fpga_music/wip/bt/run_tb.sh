#!/usr/bin/env bash
# ============================================================================
# 批量跑 wip/bt 下所有 testbench
#
# 用法：  bash fpga_music/wip/bt/run_tb.sh
# 依赖：  Icarus Verilog（iverilog / vvp）在 PATH 里
#
# 每加一个 testbench，只要在文件末尾的 run 列表里加一行。
# 判定标准：仿真输出里出现 "ALL PASS" 才算通过。
# 编译产物（可执行文件、vcd、日志）全部落在 build/，不污染源码目录。
# ============================================================================
set -u

here="$(cd "$(dirname "$0")" && pwd)"
build="$here/build"
mkdir -p "$build"

pass=0
fail=0

run() {
    local name="$1"
    shift
    # 编译
    if ! iverilog -g2005 -o "$build/$name" "$@" >"$build/$name.log" 2>&1; then
        echo "[COMPILE FAIL] $name"
        sed 's/^/    /' "$build/$name.log" | head -20
        fail=$((fail + 1))
        return
    fi
    # 仿真（在 build/ 里跑，vcd 就落在这里）
    ( cd "$build" && vvp "$name" ) >"$build/$name.out" 2>&1
    if grep -q "ALL PASS" "$build/$name.out"; then
        echo "[PASS] $name"
        pass=$((pass + 1))
    else
        echo "[FAIL] $name"
        tail -20 "$build/$name.out" | sed 's/^/    /'
        fail=$((fail + 1))
    fi
}

cd "$here"

run tb_uart_rx       tb/tb_uart_rx.v       uart_rx.v
run tb_bt_parse      tb/tb_bt_parse.v      bt_line_buf.v bt_cmd_parse.v
run tb_bt_key_table  tb/tb_bt_key_table.v  bt_key_table.v
run tb_bt_uplink_fmt tb/tb_bt_uplink_fmt.v bt_uplink_fmt.v
# 仲裁器复用了 src/ 里定稿的 uart_tx，所以编译时要把它一起带上
run tb_bt_tx_arb     tb/tb_bt_tx_arb.v     bt_tx_arb.v ../../src/uart_tx.v

# 歌曲下载：替身模块要连原始 song_rom/song_info 一起编译
run tb_bt_song_ram    tb/tb_bt_song_ram.v    bt_song_ram.v    ../sequencer/song_rom.v
run tb_bt_song_info   tb/tb_bt_song_info.v   bt_song_info.v   ../sequencer/song_rom.v
run tb_bt_song_writer tb/tb_bt_song_writer.v bt_song_writer.v bt_song_ram.v ../sequencer/song_rom.v

# 上行数据源：琴键回显 + 周期状态行
run tb_bt_note_monitor    tb/tb_bt_note_monitor.v    bt_note_monitor.v
run tb_bt_status_snapshot tb/tb_bt_status_snapshot.v bt_status_snapshot.v

# 控制命令分发 + 上行消息仲裁
# bt_cmd_apply 测的是 src/ 里那份定稿模块（整合工程用的就是它），
# 不是 wip/bt 下这份早期副本 —— 两份的端口和 S,n 取值范围已经不一样了
run tb_bt_cmd_apply tb/tb_bt_cmd_apply.v ../../src/bt/bt_cmd_apply.v
run tb_bt_up_arb    tb/tb_bt_up_arb.v    bt_up_arb.v

# 整块端到端：串口波形进，串口波形出。编译要把整条链都带上，
# 包括定稿的 uart_tx 和 wip/sequencer 里那份带下载槽的音序器
run tb_bt_top tb/tb_bt_top.v \
    bt_top.v uart_rx.v bt_line_buf.v bt_cmd_parse.v \
    bt_song_writer.v bt_song_ram.v bt_song_info.v \
    bt_cmd_apply.v bt_key_table.v bt_note_monitor.v \
    bt_status_snapshot.v bt_up_arb.v bt_uplink_fmt.v bt_tx_arb.v \
    ../../src/uart_tx.v \
    ../sequencer/sequencer_core.v ../sequencer/song_rom.v ../sequencer/note_map.v

echo "----------------------------"
echo "pass=$pass  fail=$fail"
[ "$fail" -eq 0 ]
