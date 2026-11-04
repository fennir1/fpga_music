# 测试模式（Test Mode）

现场验证用：进入后强制输出 32 个不同频率的纯音，频谱上应看到 32 个独立谱峰。

## 文件

| 文件 | 作用 |
|---|---|
| `test_mode_control.v` | 入口：T18+U21 组合键长按 1.5 s，或蓝牙 `M,1` / `M,0` |
| `test_mode_policy.v` | 策略：进入后强制音色 6、旁路效果器、关颤音、冻结滑杆、关自动演奏/吉他 |

## 进入 / 退出

- **组合键**：同时按住 **T18（音色键）** 和 **U21（颤音键）** 约 **1.5 s**。
  - 只按一个键不触发；
  - 计满后翻转一次，继续按住不会重复翻转；
  - 松开两键再按满，才能再次翻转。
- **蓝牙**：App 发 `M,1` 进入，`M,0` 退出。
- 游戏/远程演奏模式下禁止用组合键进入；蓝牙命令的过滤在 `bt_top.v`。

## 测试模式下的强制策略

| 信号 | 值 | 接到哪里 |
|---|---|---|
| `timbre_sel_out` | `3'd6`（32 分音测试音色） | `poly_voice_square.timbre_sel` |
| `fx_bypass` | 1 | `audio_effects_v2.force_bypass` |
| `vibrato_disable` | 1 | `audio_vibrato.vibrato_enable` |
| `freeze` | 1 | `slider_controls.freeze`（弯音/湿度归零） |
| `octave_disable` | 1 | `octave_control.ext_set/ext_value`（强制八度 0） |
| `autoplay_disable` | 1 | `note_merge.auto_play` |
| `guitar_disable` | 1 | `guitar_rst_n` / 混音选择 |

新增会改变声音的功能时，先在 `test_mode_policy.v` 加一个输出，再在 `top.v` 接上。

## 依赖（不要动）

测试音色本身不在这个文件夹里：

- `fpga_music/src/timbre_presets.v`：`3'd6` 分支和 `test_data()`（32 个互不相同的分音）；
- `fpga_music/src/instrument_voice_shared.v`：`3'd6: timbre_trim = 17'sd32768`。

缺任何一处，测试模式会静音或分音数不足。钢琴音色（`3'd3`）当前是 31 分音，
不影响测试模式；如果要把常规钢琴也补到 32 分音，见 `docs/test_mode_handoff.md` 第 1 节。

## 现场步骤

1. 正常上电，先弹几下确认常规音色正常（测试模式默认关闭）。
2. 同时按住 T18+U21 约 1.5 s，松开。
3. 按任意一个触摸键：应听到持续的“嗡——”混合音，无混响、无颤音。
4. 等约 50 ms（效果器湿度滑到 0 需要时间），再测频谱。
5. C4 时预期：32 根等间距竖线，从约 262 Hz 起，间隔约 131 Hz，最高约 4320 Hz
   （f0 × 1.0, 1.5, 2.0 … 16.5）。
6. 再次同时按住 1.5 s 退出。

## 已知副作用

按 T18 本身会触发一次音色切换，所以进入测试模式时底层 `timbre_sel` 会前进一格，
退出后停在新音色。这不影响频谱；如果不想保留，可把组合键换成 T21（升八度）+
Y21（降八度），一升一降净变化为 0。

## 仿真

在仓库根目录执行：

```bash
iverilog -g2005 -s tb_test_mode_control -o build/tb_tm_ctrl.vvp \
    fpga_music/sim/tb_test_mode_control.v \
    fpga_music/src/test_mode/test_mode_control.v
vvp build/tb_tm_ctrl.vvp

iverilog -g2005 -s tb_test_mode_policy -o build/tb_tm_policy.vvp \
    fpga_music/sim/tb_test_mode_policy.v \
    fpga_music/src/test_mode/test_mode_policy.v
vvp build/tb_tm_policy.vvp

iverilog -g2005 -s tb_timbre32 -o build/tb_timbre32.vvp \
    fpga_music/sim/tb_timbre32.v \
    fpga_music/src/timbre_presets.v
vvp build/tb_timbre32.vvp
```
