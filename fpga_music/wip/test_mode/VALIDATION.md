# 验证记录

日期：2026-11-03。基线：`bad85b0`。器件：GW5AST-LV138PG484AC1/I0，B 版。
工具：Icarus Verilog 12.0 devel、Node.js、Gowin V1.9.12.04 x64。

此记录对应测试模式恢复提交 `a92b7c5` 的 RTL。后续端头升音改动见 `BEND_CHANGE.md`；
下述 PnR 数值和位流哈希不代表端头升音改动后的构建结果。

## 已通过

| 检查 | 结果 |
|---|---|
| 历史控制器字节一致性 | Git blob `cff39c96ed9018f50e2bfc1bb3c103ce431bc3ac`，与 a23e46c 相同 |
| 组合键控制 | PASS，HOLD_CYCLES=50；单键不触发、阈值、长按锁存、释放再进入/退出 |
| 音色参数与回归 | PASS，32 个测试分量、钢琴 31 路、自定义 8 路、无效音色 7、测试 trim |
| 整机 Verilog-2005 展开 | PASS，全部综合 .v 清单 + Gowin 官方原语库 + GSR 根模块 |
| 四上下文共享引擎、单音符 | PASS，4096 个稳定样本，未知值/overrun/忙超时均未发生 |
| PCM FFT | PASS，32/32 个预期独立峰，无额外可比强度峰，无削顶 |

频谱输入：562.5 Hz 单音，48 kHz 样本序列，舍弃起音 512 帧；
4096 点 FFT，峰值位于 bin `48 + 24*i`，`i=0..31`。

- 32 峰幅度范围：507.7619 .. 508.2479 PCM 单位。
- 最小/最大峰幅度比：0.99904383（约 99.90%）。
- 其他 bin 的最大幅度：32.2979（包含 DC；受定点截断影响）。
- PCM 最大绝对值：13915 / 32767。
- 以上为共享引擎声部 0 的数字输出，未包含整机固定 /32 混音、主音量、DAC 和物理链路。

复现命令：`./fpga_music/wip/test_mode/run_tests.ps1 -DirectBackend`。
驱动程序异常退出的本机问题及独立编译器调用方式见 README。
全部检查以各工具返回码和断言判断，不跳过失败。

## 综合与布局布线

整机综合、布局布线、位流生成均完成。Gowin 返回码 0；
输出独立复核命令 `./fpga_music/wip/test_mode/verify_build.ps1` 通过。
构建包装器第一次运行后的文件存在性检查曾少写一层 `touch_audio/`，
已修正路径并用独立复核脚本检查实际输出，没有重复运行同一份 RTL 的综合/PnR。

| 最终 PnR 指标 | 结果 |
|---|---|
| Logic | 66,695 / 138,240（49%） |
| Register | 29,477 / 139,095（22%），Latch=0 |
| BSRAM | 115 / 340（34%） |
| DSP | 189.5 / 298（64%） |
| Worst Setup Slack | **+0.004 ns** |
| Worst Hold Slack | **+0.185 ns** |
| Setup / Hold violated endpoints | 0 / 0 |
| 各时钟 Setup / Hold TNS | 均为 0.000 ns |
| sys_clk 实际 Fmax | 50.010 MHz（约束 50 MHz） |
| PnR 耗时 | 14 分 1 秒（不含综合） |

最差 setup 路径为 HDMI FFT `power_0_s0/DOUT[8]` 到 `result_64_s0/D`；
余量非常紧，不能把本次通过当成后续任意修改/重新布局都能通过的保证。
沿用 `PR1014`：指定 V22 时钟可能使用通用布线，可能增加延迟或偏斜。
现有 SDC 只覆盖其声明的时钟/例外，不是完整的板级接口时序签核；
256.25 MHz HDMI 串行时钟报告无可用于计算 Fmax 的时序路径。
本次未改引擎时序或既有约束。

位流：`build/gowin/touch_audio/impl/pnr/touch_audio.fs`，40,898,732 字节。
SHA-256：`8d70e931f551fb3683944732ad7b847df141908fcc3c6cb0ac40a0355e1aeab7`。
完整 PnR 资源/时序原始报告保留在同目录 `touch_audio.rpt.txt`、`touch_audio.tr`，
本地构建缓存不提交 Git；重新构建可复现验证过程，不保证布局结果或位流逐字节相同。

## 验收边界

未连接下载器、未烧板、未做实物验收。
HDMI 仍显示 32 个对数频带，不能据此逐根数出 32 个独立谱峰；
详细原因和队友上板步骤见 `../../docs/test_mode_integration.md`。
