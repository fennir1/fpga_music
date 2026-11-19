# PnR 交接：下载槽 + 参数控制版

日期：2026-11-19
分支：`fix/download-slot`（已推送）
工程：`final_20261104/fpga_project_1.gprj`，顶层 `top`

## 结论

**综合通过，布线失败：只差 1 根网络未布通，没有 bitstream。**

| 资源 | 用量 | 占比 |
|---|---|---|
| CLS | 63,512 / 69,120 | **92%** |
| DSP | 289.5 / 298 | **98%** |
| BSRAM | 266 / 340 | 79% |
| Logic | 113,336 / 138,240 | 82% |

耗时：布局 19 分 12 秒，布线 1 小时 25 分，总计 1 小时 44 分，峰值内存 2.9 GB。

布线日志：`synth/build_param_pnr.log`
PnR 报告：`impl/pnr/project.rpt.txt`

## 本轮构建配置

- 保留：六首内置曲、BT 跟弹游戏（XG）、测试模式、LCD、蓝牙 App、下载槽、参数控制
- **移除**（只从本次构建）：`game_key_entry.v`（F19 本地入口）、`hdmi_game_score.v`（HDMI 跟弹页）
- 源码文件仍保留在树里，`.gprj` 里没有列
- 新增：`bt_dl_player.v`（下载 RAM + 音序器）

## 已尝试

- `place_option 3`（默认）：1 根未布通
- 11-14 的历史记录里 `place_option 4` 更差（CLS 91%→95%，未布通网络 2,651→4,634），但那是有 `game_key_entry`/`hdmi_game_score` 的版本，**本配置没有重试过 4**

## 建议的下一步（按优先级）

### 1. 降 `VOICE_COUNT`（推荐）

`src/top.v`：

```verilog
parameter integer VOICE_COUNT = 32,
```

改成 **16**，然后重跑综合 + 布线。

理由：

- App 曲谱限制 4 复音，远程键盘 8 槽，16 声部足够
- 测试模式的 32 谱峰是**单个声部的 32 个分音**，与 `VOICE_COUNT` 无关
- 比赛指标"4 声部 × 32 分音 = 128"不受影响
- DSP 98% 是主要瓶颈，降声部数能直接把它拉下来，CLS 也会降
- 不丢任何用户可见功能

预计 DSP 回到 ~180，布线成功率明显提高。

### 2. 去掉土耳其进行曲（song 5）

- 从 `.gprj` 移除 `src/autoplay/poly_sequencer.v`、`src/autoplay/poly_song_rom.v`
- 从 `src/autoplay/autoplay_player.v` 移除 `u_turkish` 实例及 song 5 分支
- 代价：少一首内置曲；基本不吃 DSP，主要省 CLS/BSRAM

### 3. 其他可减的模块

- BT 跟弹游戏（`game_core` / `game_song_bank` / `game_song_rom`）：省逻辑，丢 XG 跟弹
- HDMI FFT 频谱（`fft_spectrum` 等）：省 DSP，丢频谱可视化

## 构建命令

```bash
cd /c/Users/gzgz5/projects/fpga_music/final_20261104
"C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe" synth/build.tcl
```

注意：`run pnr` 会先把综合流程重走一遍，所以一次完整构建约 2.5–3 小时。

产物：

- 成功：`impl/pnr/project.fs`
- 时序：`impl/pnr/project.rpt.txt` 里的 slack
- 失败：`synth/build_param_pnr.log` 里的 `unrouted nets`

## 不要做的事

- 不要整体替换 `final_20261104/src/top.v`，里面已经有下载槽、参数控制和 HDMI 强制普通页的接线
- 不要改 App 的 `Protocol.kt` / `ProtocolSession.kt` / `AppViewModel.kt`，协议 v1 以 `docs/bluetooth/param_control_v1.md` 为准
- 不要用旧的 `place_option 4` 记录直接否定当前配置；那是带本地跟弹的版本

## 上板验证（出 bitstream 后）

见 `final_20261104/docs/download_slot_fix.md` 的"上板验证步骤"。
