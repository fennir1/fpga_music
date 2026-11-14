# 测试模式（Test Mode）

现场验证用：进入后强制输出 32 个不同频率的纯音，频谱上应看到 32 根独立谱峰。

对应官方要求：「测试模式下输出多路不同频率音频，频谱可观测对应数量独立谱峰，
同时可通过 RTL 代码佐证纯硬件实时合成通路。」

## 文件

| 文件 | 作用 |
|---|---|
| `test_mode_control.v` | 入口：T18+U21 组合键长按 1.5 s |
| `test_mode_policy.v` | 策略：强制音色 6、旁路效果器、关颤音、冻结滑杆、关自动演奏 |
| `../audio/timbre_presets.v` | `3'd6` 分支 + `test_data()`，32 个等间隔分音 |
| `../audio/shared_instrument_engine.v` | `3'd6: timbre_trim = 32768`，缺这行会静音 |

## 进入 / 退出

**组合键**：同时按住 **T18（黑色音色键）** 和 **U21（蓝色颤音键）** 约 **1.5 s**。

- 只按一个键不触发；
- 计满后翻转一次，继续按住不会重复翻转；
- 松开两键再按满，才能再次翻转；
- 游戏模式下禁止用组合键进入（`key_entry_enable = !bt_game_running`）。

**蓝牙**：App 发 `M,1` 进入，`M,0` 退出。这条路径由 `bt_app_link` 自己锁存成
`bt_test_mode`，`top.v` 里与组合键相或，不经过 `test_mode_control` 的 `bt_set`。

## 测试模式下的强制策略

| 信号 | 值 | 接到哪里 |
|---|---|---|
| `timbre_sel_out` | `3'd6`（32 分音测试音色） | `poly_instrument_engine.timbre_sel` 和 LCD |
| `fx_bypass` | 1 | `audio_effects_v2.force_bypass` |
| `vibrato_disable` | 1 | `audio_vibrato.vibrato_enable` |
| `freeze` | 1 | `slider_controls.freeze`（弯音/湿度归零，亮度保持） |
| `octave_disable` | 1 | `octave_control.ext_set/ext_value`（强制八度 0） |
| `autoplay_disable` | 1 | `autoplay_player.playback_inhibit` |

没有 `guitar_disable`：吉他引擎在 `poly_instrument_engine` 内部按 `timbre_sel==7`
选择（`guitar_mode`），音色被强制成 6 之后永远选不到，不必单独关。

新增会改变声音的功能时，先在 `test_mode_policy.v` 加一个输出，再在 `top.v` 接上。

## 为什么必须冻结八度和滑杆

测试音色的最高分音是基频的 16.5 倍。C4（261.6 Hz）时约 4.3 kHz，八度 +1 后约
8.6 kHz，都还在 0.45×Fs（21.6 kHz）以内；八度再往上就会触发引擎的高频保护，
高分音被逐个关掉，谱峰数量就不对了。弯音同理会把整组谱峰整体搬移。

## 现场步骤

1. 正常上电，先弹几下确认常规音色正常（测试模式默认关闭）。
2. 同时按住 T18+U21 约 1.5 s，松开。
3. 按任意一个触摸键：应听到持续的混合音，无混响、无颤音、无滑音。
4. 等约 50 ms（效果器湿度滑到 0 需要时间），再测频谱。
5. C4 时预期：32 根等间距竖线，从约 262 Hz 起，间隔约 131 Hz，最高约 4320 Hz
   （f0 × 1.0, 1.5, 2.0 … 16.5）。
6. 再次同时按住 1.5 s 退出。

## 实测结果（2026-11-13，板载验证）

固件：`impl/pnr/project.fs`，MD5 `2291bae8…`，SRAM 下载后实测。

| 项目 | 实测 | 说明 |
|---|---|---|
| 进入测试模式 | 成功 | T18+U21 长按 1.5 s |
| 声音 | 持续，无混响/颤音/滑音 | 效果器、颤音、滑杆全部被策略关掉 |
| 时域尖峰间隔 | **5.0 ms** | 分音间隔 0.5×f0，故基周期 = 2/f0 |
| 反推基频 | **≈400 Hz（G4 = 392 Hz）** | 与按下的那个键一致 |
| 频谱跨度 | 约 **390 Hz → 6.5 kHz** | 比值 ≈ 16.5 |
| 各频段高度 | 全部等高 | 普通音色的高次谐波是衰减的 |

时域周期和频域跨度是两个独立测量，都指向 `test_data()` 的 1.0×…16.5×，
互相印证。**注意**：屏幕上的频谱固定就是 32 个频段
（`dual_view_render.v` 里 `band = xmap[17:13]`，5 位），所以"数出 32 根竖条"
本身不能作为证据，真正的证据是"32 个频段全部点亮且等高"加 RTL。
要外部佐证，用手机频谱 App（如 Spectroid）对着喇叭录，能看到 32 根独立谱线。

**屏幕标题显示「演出模式」是正常的**：那一行只跟 HDMI 的演出/跟弹两个场景有关，
不反映测试模式状态，不是 bug。

## 已知副作用

按 T18 本身会触发一次音色切换，所以进入测试模式时底层 `timbre_sel` 会前进一格，
退出后停在新音色。这不影响频谱。

## 仿真

```bash
iverilog -g2005 -o /tmp/test_mode_tb.vvp sim/test_mode_tb.v \
    src/test_mode/test_mode_control.v src/test_mode/test_mode_policy.v \
    src/audio/timbre_presets.v
vvp /tmp/test_mode_tb.vvp
```

覆盖 25 项：单键不触发、双键按满才翻转、按住不重复、松开再按能翻回去、
策略表透传与强制、32 分音的频率比/幅度/衰减/初相位。
