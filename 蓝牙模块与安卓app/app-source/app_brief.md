# Android App 开发 brief（给 GPT）

- 仓库：`fennir1/fpga_music`（私有，你有读权限）
- 基线提交：`6e8b4ff`（2026-10-31 01:49）
- 任务：写一个 Android App，通过 HC-05 经典蓝牙 SPP 控制 FPGA 合成器、下载曲谱、改键位、接收演奏记录。
- 本文件是任务书；**接口只以 `docs/bluetooth/bt_protocol.md` v3 为准**。

---

## 1. 先读什么

1. `docs/bluetooth/bt_protocol.md` —— 唯一接口合同（v3），命令、回包、错误码、示例都在里面。
2. `docs/bluetooth/bt_handoff.md` —— RTL 的行为边界和已知坑。
3. 本文件 —— 范围、目录、构建、验收。

**不要读、也不要相信** `docs/bluetooth/蓝牙App功能与协议.docx`（v2 草案，已过期；可能根本不在仓库里）。
如果看到 `SONG` / `N` / `R` / `END` / `G` / `NEXT`，那都是旧版或不存在的命令，按 v3 写。

---

## 2. 硬件与传输（最容易写错的部分）

- HC-05 是 **Classic Bluetooth SPP**，不是 BLE。不要用 `BluetoothGatt`、`BluetoothLeScanner`、`BluetoothDevice.connectGatt()`。
- 串口参数：**115200 / 8N1 / ASCII 文本行 / `\n` 结尾**；收到 `\r` 直接忽略。
- 手机先在系统设置里配对 HC-05（默认 PIN `1234`）。App 只列 `BluetoothAdapter.bondedDevices`，不做自动配对。
- SPP UUID：`00001101-0000-1000-8000-00805F9B34FB`
- Android 12+ 需要 `BLUETOOTH_CONNECT` 运行时权限；≤11 用 `BLUETOOTH` / `BLUETOOTH_ADMIN`。
- 一个后台读线程 + `BufferedReader.readLine()`；写操作串行化；断线要能提示并重连，不能崩。
- `E` 行（下载音符）不需要等回复，可以连续发；`SE` 等 `DONE,n`；其它命令建议等 `OK`，超时 1 s 报错。
- `STATE,...` 是每 500 ms 主动推送，可能插在任何两条回复之间；解析器必须**忽略不认识的行**。

---

## 3. 协议要点（详细以 v3 为准）

### 阶段 1 下行

`PING`、`VER`、`T,n`、`V,n`、`O,n`、`F,n`、`B,n`、`M,n`、`L,n`、`S,n`、`X`

### 阶段 2 下行

`KEY,idx,pitch`、`KEY?`
`SB,count,fpt` → `RDY`；`E,start,dur,pitch,vel`（不回）；`SE` → `DONE,count`；`SA` → `OK`

### 上行

`PONG`、`OK`、`RDY`、`DONE,n`、`KEYS,p0,…,p11`、`ERR,c`、`VER,vX`、`K,pitch,vel,ms`、`KO,pitch,ms`、`STATE,run,song,tick`

- 错误码 1–6，见协议 §4；不要自己发明。
- `VER` 当前固件返回 `VER,v2`（字面量还没改成 v3），**不要假设版本号是 v3**，按字符串显示即可。
- 单行上限 64 字节；App 生成的行不要超长。
- **绝对不要发音频 / PCM / 波形**，只发音符事件。这是赛题红线。

### 曲谱下载的算法（App 端）

```
fpt   = 60000 / BPM          // 例：120 BPM → 500
start = 0
每个音符：E,start,dur,pitch,vel   → start += dur
每个休止：start += dur            → 不发命令
```

- `start` 必须 ≥ 1；内置曲目从 48 起步（留一拍前奏）。
- 1 tick = 1/48 拍；`dur=48` 是一拍。
- 下载槽固定 `S,8`；没下载完发 `S,8` 会回 `ERR,3`。

---

## 4. 目录与所有权

只允许写这三个位置：

- `android/`（整个 Android 工程）
- `.github/workflows/android.yml`（构建 APK 的 CI）
- `docs/bluetooth/app_*.md`（App 自己的说明）

**不要改**：

- `fpga_music/src/`、`fpga_music/wip/`、`fpga_music/top.v`
- `docs/bluetooth/bt_protocol.md`（协议正本，由 RTL 侧维护）

协议如果要改：写 `docs/bluetooth/app_change_requests.md`，不要直接改 RTL 或协议正本。

分支：从 `6e8b4ff` 开 `app/android`，小步提交。提交信息不要加任何 AI 署名（不要 `Co-Authored-By`）。

---

## 5. 技术栈与构建

- Kotlin，`minSdk 26`，`compileSdk` / `targetSdk 34`，单 module `app`。
- UI 用 Jetpack Compose（或 XML，选简单稳定的）；**不要引入第三方蓝牙库**。
- 仓库里没有 Gradle wrapper，也没有本地 Android SDK。验收靠 GitHub Actions 出 APK：
  - `actions/setup-java@v4`（Temurin 17）
  - `android-actions/setup-android@v3`
  - `gradle/actions/setup-gradle@v3`（Gradle 8.7）
  - 构建命令：`gradle :app:assembleDebug :app:testDebugUnitTest --no-daemon`
  - 用 `actions/upload-artifact@v4` 上传 `app/build/outputs/apk/debug/app-debug.apk`
- 本地不要求能编译；**CI 绿 + APK 能安装**就是验收标准。

---

## 6. 分阶段范围

### Phase 1（今天）

- Android 工程骨架、SPP 连接、行编解码、连接页、遥控页（`T/V/O/F/B/M/L/S/X`）、`PING`/`VER`、`STATE` 显示。
- 单元测试：编解码器先按协议 §8 的例子写；`docs/bluetooth/protocol_vectors.json` 由 Claude 随后补，补到就用它。
- 验收：CI 出 APK；连 PC 模拟器（`tools/bt_sim.py`，Claude 提供）能 `PING→PONG`、每条命令收到 `OK`、`STATE` 滚动。

### Phase 2

- 曲谱页：内置 2–3 首（先用仓库 `fpga_music/songs/*.song` 的文本，或自己编 JSON），App 算 `start` 前缀和，发 `SB/E/SE`，收 `DONE,n`，再 `S,8`。
- 键位页：12 键 `KEY,idx,pitch` + `KEY?` 回读；复位默认 60–71。
- 录音页：收 `K`/`KO`，按 `pitch + ms` 配对，导出成 `E` 行；`STATE.run == 1` 时标注“自动播放”。

### Phase 3

- 预设、音阶库、半音移调（纯 App，协议不用改）。
- 连接诊断、版本、日志导出。
- 稳定性：旋转、后台、断线重连、权限拒绝。

### 之后（等固件支持再做）

- `G` 跟弹、`NEXT`、循环录音、鼓垫、App 画谱。
- 这些固件目前没有，**现在不要做**。

---

## 7. 非目标

- BLE、音频流、自动配对、云同步、iOS、多语言。
- 不要为了 App 方便去改协议；不要假设固件支持未列出的命令。
- 不要在 App 里做“手机放音、板子扩音”——合规红线。

---

## 8. 交付物

- `android/` 完整工程
- `.github/workflows/android.yml`
- `android/README.md`：构建、安装、配对、演示步骤
- 单元测试 + CI 绿
- `docs/bluetooth/app_status.md`：实现了哪些命令、哪些没做、已知问题

---

## 9. 验收清单（Phase 1）

- [ ] CI 产出 `app-debug.apk`
- [ ] 安装后能拿到 `BLUETOOTH_CONNECT` 权限并列出已配对设备
- [ ] 连上 HC-05 / PC 模拟器后 `PING` 收到 `PONG`
- [ ] `T/V/O/F/B/M/L/S/X` 每条都收到 `OK`（非法值收到对应 `ERR`）
- [ ] `STATE,run,song,tick` 能实时显示，且不会打断其它回复
- [ ] 断开连接不崩溃，能重连
- [ ] 没有 BLE API、没有音频数据传输
