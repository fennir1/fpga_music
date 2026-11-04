# 测试模式交接说明（给顶层负责人）

- 日期：2026-10-28
- 目标：满足官方“现场验证要求”——测试模式下输出多路不同频率音频，频谱可观测 32 个独立谱峰。
- 对应条目：现场验证（必答）+ 拓展1 第②分支“单音加法合成分量 ≥32 路”。
- 状态：**已完成并接线（2026-11-04 更新）**。入口/策略已移到 `fpga_music/src/test_mode/`：
  `test_mode_control.v`（组合键 + 蓝牙 `M` 命令）和 `test_mode_policy.v`（强制音色/旁路/关颤音/冻结/关自动演奏/吉他）。
  现行用法和接线以 `fpga_music/src/test_mode/README.md` 为准；本文保留为设计说明和历史记录。

---

## 1. 改了什么（4 个文件）

| 文件 | 改动 | 说明 |
|---|---|---|
| `src/timbre_presets.v:150` | 钢琴第 32 个分音 | 20 次谐波（ratio_q16=1310720）。32×65536 超出 21 位上限，故取 20 次 |
| `src/timbre_presets.v:254` | 钢琴 `partial_count` 31 → 32 | 配合上一行；引擎本来就是 32 槽循环，无需改引擎 |
| `src/timbre_presets.v:191,287` | 新增 `test_data()` 和音色 `3'd6` | 32 个互不相同频率（1.0×～16.5×）、等幅 512、无自然衰减 |
| `src/instrument_voice_shared.v:259` | **一行**：`3'd6: timbre_trim = 17'sd32768;` | **不能丢**。缺这行时 `default: 0` 会把测试音静音 |
| `src/controls/test_mode_control.v` | 新模块 | 组合键长按 1.5 s 切换测试模式，输出强制音色/旁路效果器/关颤音 |
| `sim/tb_test_mode_control.v` | 新 testbench | 自检通过 |

> ⚠️ `instrument_voice_shared.v` 是你正在优化的文件。我只加了这一行 trim，其他没碰。如果你重构 trim 表，请保证 `timbre_sel == 3'd6` 时增益非零（单位增益 32768）。

> **2026-11-04 核对**：当前 `feat/poly-autoplay` 上 `3'd6`、`test_data()` 和 trim 都在，
> 测试模式可用；但上表第 1 行的钢琴第 32 分音在 7d7b43d 被回退，a92b7c5 未恢复，
> 所以 `3'd3` 现在仍是 `partial_count=31`。这只影响常规钢琴，不影响测试模式的 32 峰。
> 需要时按上表补回 `piano_data(5'd31)` 和 `partial_count=32`。

---

## 2. 顶层需要接的 6 根线

```verilog
// 1) 音色键补一根 held（现在 u_timbre_button 的 .held() 是空的）
wire timbre_held;
button_event #(...) u_timbre_button (
    .clk(sys_clk), .rst_n(audio_rst_n),
    .button_in(button_timbre_s),
    .held(timbre_held),                 // ← 新增
    .press_event(timbre_press), .release_event()
);

// 2) 测试模式开关
wire        test_mode;
wire [2:0]  timbre_sel_engine;
wire        fx_bypass;
wire        vibrato_disable;

test_mode_control u_test_mode (
    .clk(sys_clk), .rst_n(audio_rst_n),
    .timbre_held(timbre_held),
    .vibrato_held(vibrato_held),        // 已有信号
    .timbre_sel_in(timbre_sel),         // 来自 timbre_control
    .test_mode(test_mode),
    .timbre_sel_out(timbre_sel_engine),
    .fx_bypass(fx_bypass),
    .vibrato_disable(vibrato_disable)
);

// 3) 引擎改用 timbre_sel_engine
poly_voice_square #(...) u_engine (
    ...
    .timbre_sel(timbre_sel_engine),     // ← 原来是 timbre_sel
    ...
);

// 4) 效果器湿度：测试模式置 0（0 = 纯干声，已确认 fx_wet_control 的映射）
.fx_wet_position(fx_bypass ? 7'd0 : 7'd64),

// 5) 颤音：测试模式关掉
.vibrato_enable(vibrato_held && !vibrato_disable),
```

另外把新文件加进 `src/sources.f`：

```
controls/test_mode_control.v
```

可选（各 2 行，不做也行）：
- RGB 指示：`(test_mode) ? 24'h080008 : ...`（紫色表示测试模式）。
- UART 上报：`music_status_report` 加一个 `test_mode` 字段，方便现场确认。

---

## 3. 已验证的证据

| 项目 | 结果 |
|---|---|
| `tb_timbre32.v`（音色表） | `PASS: piano 32 partials, other timbres unchanged` |
| `tb_test_mode_control.v`（新） | `PASS: test mode control`（进入/退出/锁存/单键不触发/计数饱和） |
| 端到端引擎仿真（4 声部，48 kHz） | 6000 帧，`overrun=0`，`maxabs=10549/32767`，不削顶 |
| 频谱分析 | 32 个预期频点 **32/32** 是谱峰；峰/边带抑制约 95 dB；32 峰电平 0.997～1.000；独立 1 Hz 扫描恰好 32 个峰 |
| 全设计编译 | `iverilog -g2005 -s top -f sources.f` → OK |
| 新模块 lint | `iverilog -Wall` 无告警 |

复现命令（在 `fpga_music/` 下）：

```bash
iverilog -g2005 -s tb_test_mode_control -o tb_tm.vvp \
    sim/tb_test_mode_control.v src/controls/test_mode_control.v
vvp tb_tm.vvp

cd src && iverilog -g2005 -s top -o top.vvp -f sources.f
```

---

## 4. 现场操作步骤

1. 正常上电，先弹几下确认常规音色正常（测试模式默认关闭）。
2. **同时按住「音色键 T18」和「颤音键 U21」约 1.5 s**，松开。
3. 按任意一个触摸键：应听到持续的“嗡——”混合音（32 个纯音），无混响、无颤音。
4. 频谱仪/电脑声卡观察：**32 根等间距、等高竖线**。
   - C4 时从约 262 Hz 起，间隔约 131 Hz，最高约 4320 Hz（f0 × 1.0, 1.5, 2.0 … 16.5）。
5. 再次同时按住 1.5 s 退出，恢复原音色。

注意事项：

- **测量前等约 50 ms**：效果器湿度从 64 滑到 0 需要约 43 ms，太早测谱峰会被混响糊开。
- 进入测试模式时，音色键本身会产生一次 `press_event`，底层 `timbre_sel` 会前进一格；退出后停在新音色，属可接受副作用。若不想保留，可把组合键换成「升八度 T21 + 降八度 Y21」（净变化为 0）。
- 测试模式下音量旋钮仍然有效，建议保持默认 96。

---

## 5. 合并注意事项

1. **不要覆盖** `instrument_voice_shared.v:259` 的 `3'd6` trim。
2. `timbre_presets.v` 的 `3'd6` 分支、`test_data()`、钢琴 `5'd31` 分音要一起合入；缺任何一个测试模式都不成立。
3. `partial_count = 6'd32` 依赖引擎 32 槽循环；`partial_index` 是 5 位（0..31），引擎在 `index==31` 跳转，**不需要改引擎**。
4. **不要**把 `controls/timbre_control.v` 改成能输出 6——测试模式只应由顶层强制进入，正常按键流程不应可达。
5. 合并后建议跑一遍 `tb_timbre32` 和 `tb_test_mode_control`，并做一次测试音色的频谱检查。

---

## 6. 对未来功能的约束（重要）

**所有会改变声音的演奏控制，在测试模式下必须能被关掉**，否则谱峰会被抹开：

| 新功能 | 测试模式下 |
|---|---|
| 弯音 / 滑杆 | 弯音值置 0 |
| 颤音深度 | `vibrato_disable` 已提供 |
| 效果器湿度 | `fx_bypass` 已提供 |
| 八度移调 | `octave_disable` 强制归零（高八度会让高分音超过 0.45·Fs） |
| 音序器 / 自动演奏 | 停止 |
| 8 声部 / 和弦模式 | 不影响 |

建议把 `test_mode` 当成全局“冻结演奏”信号。滑杆模块会预留 `freeze` 输入，顶层可直接接 `test_mode`。

---

## 7. 仍未做

- [x] 顶层接线（2026-11-04 完成，`sources.f` 已废弃，改接 `integration-files.json` / `integration.tcl`）
- [ ] 上板实测频谱（需要频谱仪或电脑声卡）
- [ ] 可选：RGB / UART 指示测试模式
- [ ] 工作区改动尚未提交（`top.v`、新模块、TB、构建清单；另有 LED 改动混在工作区）
- [ ] 钢琴第 32 分音回归（见第 1 节 2026-11-04 核对；不影响测试模式）

---

## 8. 可直接发给队友的话

> 测试模式的 RTL 我做完了，改动在 4 个文件（详见 `docs/test_mode_handoff.md`）：
> 1. `timbre_presets.v`：钢琴补到 32 分音；新增测试音色 6（32 个不同频率、等幅、无衰减）。
> 2. `instrument_voice_shared.v`：**只加了一行** `3'd6: timbre_trim = 17'sd32768;`，不加这行 6 号音色静音，合并时别覆盖。
> 3. 新模块 `controls/test_mode_control.v`：同时按住 T18+U21 约 1.5 s 切换测试模式，输出强制音色 6、效果器湿度 0、颤音关。
> 4. 新 TB `sim/tb_test_mode_control.v`，已 PASS。
>
> 你那边只需要接 6 根线（片段在文档第 2 节）：timbre 键补 `.held`、例化 `test_mode_control`、引擎 `.timbre_sel` 改接 `timbre_sel_engine`、效果器 `.fx_wet_position` 加 `fx_bypass ? 0 : 64`、颤音 `.vibrato_enable` 加 `&& !vibrato_disable`，再把新文件加进 `sources.f`。
>
> 验证结果：音色表 TB PASS；4 声部端到端仿真 6000 帧 overrun=0；频谱 32/32 个峰，电平 0.997～1.000；全设计编译 OK。
>
> 现场：按住两个键 1.5 s 进入，等 50 ms 再测频谱，32 根柱子从约 262 Hz 起、间隔约 131 Hz；再按 1.5 s 退出。测试模式下音色键仍会让底层音色前进一格，退出后停在新音色，属于可接受副作用。
