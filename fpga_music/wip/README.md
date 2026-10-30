# wip/ — 音序器 + LCD 状态屏（暂未并入 src/）

队友把 `src/` 留给**确定好的代码**，所以这一套还没定稿的东西先放这里。
功能本身是完成的：RTL + 模块级/端到端仿真全过，只是**还没接进 `top.v`**。

## 里面有什么

| 文件 | 作用 | 验证 |
| --- | --- | --- |
| `sequencer/sequencer_core.v` | 走带、预取、起音/收音、曲终、循环 | `sim/tb_sequencer_core.v` PASS |
| `sequencer/note_map.v` | 绝对音高 → 键槽位（音名 % 12）+ 八度档位 | `sim/tb_note_map.v` PASS（0..127 穷举） |
| `sequencer/song_rom.v` | **自动生成，勿手改**（`tools/song2rom.py` 输出到这） | `sim/tb_sequencer_*` 逐事件核对 |
| `lcd/lcd_spi_tx.v` | 4 线 SPI 字节发送器（模式 0，高位先出） | 整帧仿真 |
| `lcd/st7789_init_rom.v` | 58 条 ST7789 初始化命令表（照队友 `lcd_init.c` 抄的） | 上板 |
| `lcd/st7789_driver.v` | 复位 / 初始化 / 窗口命令 / 逐点送色 | 上板 |
| `lcd/lcd_font8x8.v` | 8×8 点阵（A~G、#、0~9、-、空格） | 出图检查 |
| `lcd/lcd_status.v` | 画面布局 + 刷屏状态机（对外 6 根引脚） | `sim/tb_lcd_status.v` PASS（76800 像素全对） |
| `touch_audio.cst` | 引脚约束：7 个按键重排 + 压力/滑杆给 LCD 让位 + LCD 6 根 SPI | 综合时报不冲突即可 |
| `sources.f` | 综合文件清单（含那 5 个 lcd 文件） | 见下面"合并办法" |
| `bt/*.v` | 蓝牙：串口收发、命令解析、曲谱下载槽、键位表、演奏回显、上行仲裁 | `wip/bt/run_tb.sh` 13/13 PASS |

蓝牙那一套的接线说明在 **`docs/bluetooth/bt_handoff.md`**，
接口正本（App 端看的）是 `docs/bluetooth/bt_protocol.md`——正本已经按实际 RTL 同步过，
两份文档的第 3、4 节现在一致。

`note_merge.v`、`song_control.v`、`led_guide.v`、`ws2812_chain.v` 是之前就提过、
已经在 `src/` 里的，不在这里。

## 怎么跑仿真

在 `fpga_music/fpga_music/sim` 下（和以前的命令比，只换了 `../src/` → `../wip/`）：

```bash
# 音序器单独
iverilog -g2005 -s tb_sequencer_core -o tb_core.vvp tb_sequencer_core.v \
  ../wip/sequencer/sequencer_core.v ../wip/sequencer/song_rom.v \
  ../wip/sequencer/note_map.v && vvp tb_core.vvp

# 音序器 → 合流 → 12 灯 端到端（小星星）
iverilog -g2005 -s tb_sequencer_chain -o tb_chain.vvp tb_sequencer_chain.v \
  ../wip/sequencer/sequencer_core.v ../wip/sequencer/song_rom.v \
  ../wip/sequencer/note_map.v \
  ../src/sequencer/note_merge.v ../src/led/led_guide.v && vvp tb_chain.vvp

# 第 4 首致爱丽丝（66 事件）
iverilog -g2005 -s tb_fur_elise_chain -o tb_fe.vvp tb_fur_elise_chain.v \
  ../wip/sequencer/sequencer_core.v ../wip/sequencer/song_rom.v \
  ../wip/sequencer/note_map.v \
  ../src/sequencer/note_merge.v ../src/led/led_guide.v && vvp tb_fe.vvp

# 音高映射穷举 + 跨八度走带
iverilog -g2005 -o tb_nm.vvp tb_note_map.v ../wip/sequencer/note_map.v && vvp tb_nm.vvp
iverilog -g2005 -o tb_w.vvp tb_sequencer_wide.v song_rom_wide.v \
  ../wip/sequencer/sequencer_core.v ../wip/sequencer/note_map.v && vvp tb_w.vvp

# LCD 整帧
iverilog -g2005 -o tb_lcd.vvp tb_lcd_status.v \
  ../wip/lcd/lcd_font8x8.v ../wip/lcd/lcd_spi_tx.v \
  ../wip/lcd/st7789_init_rom.v ../wip/lcd/st7789_driver.v \
  ../wip/lcd/lcd_status.v && vvp tb_lcd.vvp
```

改谱：`songs/*.song` 改完跑 `py tools/song2rom.py`，它会写到
`fpga_music/wip/sequencer/song_rom.v`。试听用 `py tools/song_preview.py`。

## 定稿后怎么并回 src/

1. `sequencer/` 三个文件 → `src/sequencer/`（其中两个是覆盖，`note_map.v` 是新增）
2. `bt/` 整个目录 → `src/bt/`（`docs/bluetooth/bt_handoff.md` 里已经按这个路径写了）
3. `lcd/` 整个目录 → `src/lcd/`
4. `touch_audio.cst` → `src/touch_audio.cst`
5. `sources.f` → `src/sources.f`，然后 `sh synth/gen_run_syn.sh` 重新生成 `synth/run_syn.tcl`
6. `tools/song2rom.py` 里的 `out_path` 从 `wip/sequencer` 改回 `src/sequencer`
7. `docs/led_guide_handoff.md`、`docs/lcd_handoff.md`、`docs/bluetooth/bt_handoff.md`
   里的 `wip/` 路径改回 `src/`
8. 删掉这个目录

`top.v` 的接线片段在 `docs/led_guide_handoff.md` 第 3 节和 `docs/lcd_handoff.md` 第 3、4 节。
