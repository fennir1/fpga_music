# 无弦之琴 Android · 0.1.0

原生 Kotlin / Compose，Android 8.0（API 26）及以上。仅使用 HC-05 Classic Bluetooth SPP。
接口基线：`6e8b4ff` 的 `docs/bluetooth/bt_protocol.md` v3。

## 获取 APK

进入仓库 Actions → Android APK → app/android 分支最近一次成功运行 → Artifacts →
`wuxianqin-debug-apk`，解压并将 `app-debug.apk` 传到手机安装。
这是用于联调的 debug APK；不是商店发布包。每次 CI 的临时 debug 签名可能不同，若提示
签名冲突，卸载旧测试版再安装（会清除应用数据）。

没有提交 Gradle wrapper。CI 安装 Gradle 8.7、Temurin JDK 17、Android SDK 34，执行：

```sh
cd android
gradle :app:assembleDebug :app:testDebugUnitTest :app:lintDebug --no-daemon
```

本地也可使用同样环境，设置 `ANDROID_HOME` 或 `local.properties` 的 `sdk.dir`。
构建输出：`app/build/outputs/apk/debug/app-debug.apk`。

## 手机操作

1. 给板子和 HC-05 上电，烧录已接入 `bt_top` 的固件。原始电气回环固件不能通过握手。
2. 在手机系统蓝牙设置中配对 HC-05（按模块设置输入 PIN，通常为 1234）。
3. 启动应用，Android 12+ 授予“附近设备”权限；拒绝后可以再次申请或进入应用设置。
4. 刷新已配对设备，选择 HC-05。连接后依次发送 `PING`、`VER`，握手完成才开放遥控。
5. 遥控页选择音色、调整音量（松手发送）、八度、效果器、颤音、测试模式、LED 指引。
6. 点内置曲目开始播放，播放位置由 `STATE` 更新。结束演示先点“停止播放”，再断开。
7. 意外断线后可在连接页点“重连”。断开手机不会自动停止板子当前播放。

手机侧没有串口波特率设置；115200 / 8N1 是 HC-05 与 FPGA 间的 UART 配置。
SPP UUID：`00001101-0000-1000-8000-00805F9B34FB`。
不扫描、不自动配对，不申请位置或扫描权限，不传输音频。

## 当前范围

- 已实现 `PING / VER / T / V / O / F / B / M / L / S / X`。
- `T,7` 编码支持，但吉他入口未开放，等待 RTL 接通；`T,6` 被拒绝。
- 支持播放槽 8，但本版没有下载 UI，空槽将显示 `ERR,3`。
- 所有上行格式可解析；`K/KO/KEYS/RDY/DONE` 暂不提供录音或下载业务。
- 固件版本原样显示，允许 `VER,v2`，不假设版本字符串等于协议文档版本。
- 音色使用编号，未推测未确认的音色名称。
- 旋转屏幕保留连接与当前会话；不自动恢复已被系统杀死的进程、不后台无限重连。
  暂无前台服务：短暂切到后台可能继续接收，系统回收后需重新连接。
- 只在 `OK` 后标记手机设置已接受；本地硬件旋钮/按键变化暂时不能同步这些显示。
- 最近 80 条日志只留在内存，页面显示末 25 条，不存储设备地址到外部文件。

## 通信与测试

`Protocol.kt`：纯 Kotlin 编解码及长度受限的分行器，CR 在任意位置忽略，超长或非 ASCII
行丢弃到下一次 LF 后恢复。避免无换行输入导致 `readLine()` 无限增长内存。
`ProtocolSession.kt`：单个在途命令、匹配对应回包、推送独立分发；1 秒超时主动关闭连接。
协议没有事务 ID，超时后不能继续使用旧连接，以免迟到的 OK 误确认下一条命令。
另有独立超时任务关闭 socket，确保原生阻塞读写能被解除。连接超时 15 秒。
`BluetoothTransport.kt`：一个后台读取通路，串行写入；取消/断线通过关闭 socket 中止 I/O。
`AppViewModel.kt`：持有会话，旧连接的回调通过代次编号隔离。

单元测试覆盖 §8 回复示例、所有 Phase 1 命令边界、错误码、分片/CRLF/超长恢复、
异步推送、命令串行化、超时后拒绝排队命令、设备断开和取消。
CI 还执行 Android Lint。真实安装/权限弹窗/蓝牙射频链路/硬件出声需实机验收。

如使用 PC 模拟器，PC 必须提供已配对的 Classic Bluetooth RFCOMM/SPP 服务。
仅在 PC 上打开 TCP 端口或普通 USB 串口并不能供这个 App 连接。
`tools/bt_sim.py` 与共享协议测试向量在此基线未提供；本版未声称完成该项联调。
