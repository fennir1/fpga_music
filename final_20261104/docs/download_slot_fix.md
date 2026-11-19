# 下载槽链路修复记录（final_20261104）

日期：2026-11-19

## 结论

决赛工程 `final_20261104` 的下载槽（`S,8`）此前**没有完整链路**：

- `bt_song_writer` 的 `dl_valid / dl_events / dl_fpt / dl_length` 输出悬空；
- `bt_cmd_apply` 的 `dl_valid` 固定接 `1'b0`，所以 `S,8` 永远回 `ERR,3`；
- 工程里没有下载 RAM，也没有下载音序器；`autoplay_player` 只认内置曲 ROM。

本次补齐：**蓝牙接收 → 下载 RAM → 头部/有效标志 → 下载音序器 → 12 槽发声 → 状态回报**。

## 根因与关键位置

| 问题 | 位置 | 修复 |
|---|---|---|
| writer 头部悬空 | `src/bt/bt_app_link.v` u_writer 实例 | 引出 `w_dl_valid/w_dl_events/w_dl_fpt/w_dl_length`，并作为模块输出转给播放器 |
| `S,8` 永远拒绝 | `src/bt/bt_app_link.v` u_apply `.dl_valid(1'b0)` | 改接 `w_dl_valid` |
| 没有下载 RAM | 全工程无 `bt_song_ram` 例化 | 新增 `src/bt/bt_dl_player.v`，内置 256×36 可写 RAM |
| 没有下载音序器 | `autoplay_player` 只有内置 ROM 路径 | `autoplay_player` 增加 song 8 音源，与内置曲/出埃及记/土耳其进行曲并列 |
| 下载时不停止播放 | 无 | `bt_app_link` 在 SB 那一拍强制 `playback_run=0` 并打 `restart` |
| 下载曲显示小星星谱面 | `hdmi_view` 只认 `force_guide` | 新增 `force_performance`，song 8 播放期间强制回普通演奏页 |

## 修改文件

RTL：

- `src/bt/bt_dl_player.v`（新增）
- `src/bt/bt_app_link.v`
- `src/autoplay/autoplay_player.v`
- `src/hdmi/hdmi_view.v`
- `src/top.v`
- `fpga_project_1.gprj`（加入 `bt_dl_player.v`）

仿真：

- `sim/tb_dl_chain.v`（新增）

App：

- `AppViewModel.kt`：新增 `TransferPhase/TransferStatus`；下载阶段区分「正在发送 / 设备接收完成 / 失败」
- `MusicPages.kt`：新增 `TransferPanel`，明确区分「手机已保存 / 设备接收完成 / 正在琴上播放」
- `Music.kt`：录音力度保留 7 位，导出时四舍五入压到协议 5 位
- `UserLibrary.kt`：录音库力度范围改为 0..127
- `MusicTest.kt`：新增力度转换测试

## 行为约定

- 内置曲 0–5 不变；下载槽固定为 8，`S,8` 播放。
- 一次只保存一首；`SB` 到达即作废旧曲（`dl_valid=0`），`SE` 数量对上才恢复。
- 下载中 / 取消 / 失败：`dl_valid=0`，`S,8` 回 `ERR,3`。
- 下载事件：`E,start,dur,pitch,vel`，1 tick = 1/48 拍；`start` 1..32767，`dur` 1..255，`pitch` 0..127，`vel` 1..31。
- 槽位 `slot = pitch % 12`；同一音名不可重叠（App 已校验），不同音名可同时发声。
- `restart`/`X`/曲终/复位都会清 gate；`song_end` 由下载音序器实际状态给出。
- 下载播放期间：远程琴键 / 鼓垫 / 跟弹 / 测试模式通过现有 `playback_inhibit` 停止播放并拒绝 `S`。
- HDMI：song 8 播放期间 `force_performance=1`，不再显示固定的小星星谱面。

## 验证状态

| 检查 | 结果 |
|---|---|
| RTL 模块仿真 `tb_dl_chain` | **通过**：四个单音、同拍和弦、替换旧曲、无效槽 `S,8` 拒绝、曲终清音 |
| `bt_app_link` 端口 elaboration（iverilog） | **通过** |
| Gowin 综合（最终 RTL） | **通过**：Logic 113,242 / 138,240（82%，94,431 LUT + 18,811 ALU），Register 55,610 / 139,095（40%），BSRAM 234 / 340（69%），DSP 未新增乘法器 |
| Gowin 布局布线 | **失败**：1 根网络未布通（CLS 92%、DSP 98%），未生成 bitstream；分析与建议见 `docs/pnr_handoff.md` |
| Android 单元测试 | **通过**：合并 `ui/app-redesign-20261119` 后 47 项全过 |
| Android `assembleDebug` | **通过**：debug APK 8.85 MB |
| 上板 | **未执行**（需要实际硬件） |

## 产物

- Android APK：`蓝牙模块与安卓app/app-source/android/app/build/outputs/apk/debug/app-debug.apk`
- FPGA 最终网表：`final_20261104/impl/gwsynthesis/project.vg`
- FPGA 综合报告：`final_20261104/impl/gwsynthesis/project_syn.rpt.html`
- 未生成 bitstream（布线失败：1 根网络未布通，见 `pnr_handoff.md`）

## 上板验证步骤（建议）

1. 烧录本次生成的 bitstream，手机连接 HC-05。
2. 下载 4 个单音（例如 60/62/64/65，起点 48/96/144/192，时长 24），确认 App 显示「设备接收完成」。
3. 发 `S,8`，确认实际发声、`STATE` 的 `song=8`、`tick` 递增。
4. 播放中发 `X`，确认无残留音；再发 `S,8` 从头播放；等曲终确认自动停止。
5. 下载另一段，确认替换旧曲；再播放内置曲 0–5，确认未受影响。
6. 实体琴弹一小段 → App 录音保存 → 回传 → `S,8`，确认音高/时值/力度大致正确。
7. 下载中途断开，确认 `S,8` 回错误且内置曲仍可播放。
