# Android 第一版状态

- 基线：6e8b4ff；开发分支：app/android。
- 范围：Phase 1，工程、连接、遥控、播放状态、错误提示、单元测试与 APK CI。
- 已实现命令：PING、VER、T（UI 0–5）、V、O、F、B、M、L、S（0–3、8）、X。
- 上行解析：PONG、OK、RDY、DONE、KEYS、ERR 1–6、VER、K、KO、STATE。
- 未实现业务：曲谱下载、键位编辑、录音导出、音阶预设、日志导出、后台保活。
- 未开放吉他 UI：固件尚未接通。未加入 G、NEXT 或其他不存在的命令。
- 无 BLE、PCM/波形流、自动配对、云服务或第三方蓝牙依赖。

## 验证状态

- 2026-10-31：代码提交 `c69a3d7b7687d193d3ec69ea1b738c809e6cb6d1` 的 CI 全部成功：assembleDebug、testDebugUnitTest、lintDebug。
- 协议与会话共 11 个单元测试通过；Android 8.0 导航栏兼容问题已修复。Lint 仍有非阻断警告（固定的 SDK/依赖版本、应用图标及数据迁移规则），不代表实机验证完成。
- [成功构建与测试报告](https://github.com/fennir1/fpga_music/actions/runs/41184048246)
- [下载 debug APK 压缩包](https://github.com/fennir1/fpga_music/actions/runs/41184048246/artifacts/13036486759)：解压后安装 app-debug.apk。
- 尚未实测：APK 安装、手机运行时权限、HC-05/PC SPP 模拟器、板上控制与声音。
- 基线无 tools/bt_sim.py 或 protocol_vectors.json，后续加入后需再对齐联调。

## 实机验收

- [ ] APK 安装后申请权限，拒绝不会崩溃，授权后列出配对设备。
- [ ] PING/PONG 与 VER 握手成功，显示实际版本字符串。
- [ ] T/V/O/F/B/M/L/S/X 收到 OK，板上对应功能确实改变。
- [ ] STATE 持续刷新且不会抢占命令回复。
- [ ] 空下载槽 S,8 显示 ERR,3，随后普通命令仍可用。
- [ ] 关闭设备、关闭手机蓝牙、连接超时后可手动重连。
- [ ] 命令超时断开旧会话，重连前控制禁用。
- [ ] 旋转屏幕不重复连接；短暂切后台再返回可恢复显示。

## 已知约束

手机的已接受设置不是板子完整实时状态；板上按键改动不会同步音色/音量/效果器。
连接后不主动覆盖板子设置。音量 64 是初始草稿值，未发送前显示“已接受：未知”。
应用不保证长期后台保活，进程被杀后需重连。停止需显式 X，断线不会停播。
所有 RTL 和协议正本均未改动；集成问题见 app_change_requests.md。
