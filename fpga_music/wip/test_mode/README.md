# 32 分量测试模式

此目录存放恢复自 `a23e46c` 的控制器、可复现验证脚本和独立构建产物。
顶层接线和音色表最小修改在 `../../src/`；完整说明见
[`../../docs/test_mode_integration.md`](../../docs/test_mode_integration.md)。

```powershell
./fpga_music/wip/test_mode/run_tests.ps1
./fpga_music/wip/test_mode/build.ps1
```

需要 Icarus Verilog、Node.js 和 Gowin V1.9.12.04。
如果 Windows Icarus 驱动生成输出后崩溃，使用
`./fpga_music/wip/test_mode/run_tests.ps1 -DirectBackend`：依次运行同一安装的
`ivlpp` 和 `ivl`，分别检查返回码，不忽略编译失败。

所有仿真、PCM、FFT JSON、Gowin 工程和固件输出到此目录的 `build/`（Git 忽略）。
脚本只构建，不连接下载器。构建脚本自动重定位原综合清单中的绝对路径，
保留 SSPI/CPU GPIO 选项；无需在原作者路径下运行。

**限制：现有 HDMI 是 32 个对数频带，不是 32 个独立频率峰。**
本模式生成 32 路等幅分量；保持 HDMI 不变的前提下，不能承诺屏上逐根数出 32 个峰。
