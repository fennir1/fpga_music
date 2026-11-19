# 协作约定（Claude / ChatGPT）

更新时间：2026-11-19

## ChatGPT 当前界面工作（2026-11-19）

- 分支：`ui/keymap-status-20261119`，基于 `fix/download-slot` 的 `61d1504`。
- 范围：新增键位草稿模型、键位页和测试；`MainActivity.kt` 仅接入键位页与保存草稿。
- 共享文件 `MusicPages.kt` 仅移出旧 `KeyPage`；保留 Claude 的 `TransferPanel` 及曲谱、录音页调用。
- 不修改 RTL、工程约束、`AppViewModel.kt` 或协议层；使用现有 `KEY?` / `applyKeys`，无需重新 PnR。
- 使用独立源码和构建目录；请在合并本分支前避免同时编辑上述键位页面文件。

## 当前状态

- 当前分支：`fix/download-slot`（基于 `feat/poly-autoplay` 的 `d4659ea`）
- 已合并：`origin/ui/app-redesign-20261119`、`origin/ui/keymap-status-20261119`
- 验证：59 项 JVM 单元测试全过；`assembleDebug` 通过；APK 8.87 MB
- FPGA：当前为下载槽验证配置（无本地跟弹入口/HDMI 跟弹页）；最终配置尚未重跑综合与布线
- 参数协议草案：`docs/bluetooth/param_control_draft.md`（待确认后再动 RTL）
- `final_20261104/docs/claude_changes.patch` 已被 git 历史取代，仅作历史参考

## 目的

两边同时改代码时，避免互相覆盖。原则：**先看状态，再动手；一个文件同一时间只由一方修改。**

## 当前分工（建议）

| 范围 | 负责方 | 文件 |
|---|---|---|
| FPGA RTL：下载槽链路 | Claude | `final_20261104/src/bt/*`、`src/autoplay/autoplay_player.v`、`src/hdmi/hdmi_view.v`、`src/top.v`、`fpga_project_1.gprj` |
| FPGA 仿真与构建 | Claude | `final_20261104/sim/*`、`synth/*` |
| App 协议与传输层 | Claude | `AppViewModel.kt`、`Music.kt`、`ProtocolSession.kt`、`UserLibrary.kt` |
| App 界面与交互 | ChatGPT（已合并到 `fix/download-slot`） | `MainActivity.kt`、`ui/*`、`features/RemotePianoPage.kt`、`features/PianoLayout.kt`、`features/FeaturePages.kt` |

`MusicPages.kt` 目前两边都可能动：Claude 已加 `TransferPanel`（下载/播放状态）。如果 ChatGPT 要重排界面，请先读这个文件，保留 `TransferPanel(state)` 的调用。

## 操作流程

1. 动手前先跑 `git status` 和 `git diff --stat`，确认没有别人未提交的改动。
2. 不要用 `git checkout --`、`git reset --hard`、`git clean`。
3. 每次只改自己负责的文件；需要改对方的文件时，先在这里登记，或者让另一方改。
4. 每完成一小块就提交一次（或至少生成 patch），提交信息写清楚范围。
5. 两边都要构建时，使用各自的构建目录；Claude 当前在 `C:\Users\gzgz5\toolchain\appbuild` 做 ASCII 路径构建，源码仍以仓库为准。

## Claude 本轮改动清单

RTL / 工程：

- `final_20261104/src/bt/bt_dl_player.v`（新增）
- `final_20261104/src/bt/bt_app_link.v`
- `final_20261104/src/autoplay/autoplay_player.v`
- `final_20261104/src/hdmi/hdmi_view.v`
- `final_20261104/src/top.v`
- `final_20261104/fpga_project_1.gprj`
- `final_20261104/sim/tb_dl_chain.v`（新增）
- `final_20261104/docs/download_slot_fix.md`（新增）

App：

- `AppViewModel.kt`（TransferStatus、下载阶段、S,8 提示）
- `Music.kt`（录音力度 7→5 位转换）
- `MusicPages.kt`（新增 TransferPanel）
- `UserLibrary.kt`（录音库力度范围）
- `MusicTest.kt`（力度转换测试）
- `ProtocolTest.kt`（S 合法值改为 0–5、8）

完整 patch：`final_20261104/docs/claude_changes.patch`

## 冲突处理

如果两边改了同一个文件：

1. 不要直接覆盖。先保留两份：`文件.claude` / `文件.chatgpt`。
2. 用 `git diff --no-index 文件.claude 文件.chatgpt` 看差异。
3. 人工合并后，两边都重新构建一次。
