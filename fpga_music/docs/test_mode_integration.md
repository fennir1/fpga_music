# 测试模式恢复与接入

日期：2026-11-03。基于主线 `bad85b0`；不烧板、不改整机声部数、效果器或 HDMI 参数。

## 实现范围

- `wip/test_mode/test_mode_control.v` 与 `a23e46c:fpga_music/src/controls/test_mode_control.v`
  逐字节相同，UTF-8 无 BOM；目录内属性防止 Windows checkout 改写换行。
- 旧交接文档的实际历史路径是 `docs/test_mode_handoff.md`，不是 `fpga_music/docs/`。
  旧文档要求把钢琴改成 32 路、修改效果器接线的部分不适用于此次恢复。
- `src/timbre_presets.v` 仅恢复旧 `test_data` 函数和音色 6 分支，并修正相关注释。
  测试分量为 `f0 * (1 + i/2)`，`i=0..31`；每路 level=512，无自然衰减，
  初相位为 `i/32` 圈。钢琴仍是 31 路，自定义音色仍是 8 路，7 仍无效。
- `src/instrument_voice_shared.v` 仅为音色 6 增加单位增益 trim 一行。
- `src/top.v` 接入长按控制器：引擎音色选择、音色键 held、滑杆 freeze、颤音禁止。
  正常音色键的输出范围仍为 0..5；`fx_bypass` 保留接线，实际干声通过已有
  `slider_controls.freeze` 使湿度归零，无需修改效果器。
- `synth/run_syn.tcl` 只补入新模块，不改引脚或选项。
  新脚本、测试音频 TB、频谱检查器和构建缓存都放在 `wip/test_mode/`。

## 现场操作（队友上板）

1. 确认是 GW5AST-LV138PG484AC1/I0、B 版、50 MHz，烧录本分支生成的
   `wip/test_mode/build/gowin/touch_audio/impl/pnr/touch_audio.fs`。
   先松开所有触摸键，确认正常模式可演奏。
2. 同时按住 T18（音色）和 U21（颤音）约 **1.6 秒**，然后松手。
   控制器在消抖后保持 75,000,000 个 50 MHz 时钟（1.5 秒）翻转一次；
   持续按住不会重复翻转，释放后才能再次触发。
3. 只按住一个触摸音符，建议 **B4 到 C6**，不要同时按多个键。
   基音须低于约 1309 Hz，否则引擎的既有 0.45×48 kHz 高频保护可能屏蔽高端分量。
4. 等约 **50 ms** 后观察。湿度更新和斜坡、弯音回零需要时间；
   如果原来湿度滑杆较高，也应等待斜坡结束。
5. 通过音频输出接声卡/频谱仪，以线性频率轴检查 32 个等间距峰。
   B4 时基音约 493.88 Hz，间隔约 246.94 Hz，最高约 8149.07 Hz。
   等幅指音源分量的数字幅度；实体音频链路及 FFT 窗泄漏可能影响显示峰高。
6. 松开音符，再同时按住 T18+U21 约 1.5 秒退出，松手后测试正常音色。

组合键中的音色键仍产生正常按下事件，每次组合键操作都可能推进底层音色一档；
测试时强制为 6，退出后显示/使用底层当前音色。这是接受的既有边界。
控制器原始注释写“松开两键”，但代码实际在**任意一键释放**时就重新武装，原样保留。

## HDMI 显示限制（尚未完成的原目标）

现有 `src/hdmi/fft_spectrum.v` 对 1024 点 FFT 的正频率结果进行 **32 组对数频带聚合**，
每组只输出一个 8 位高度，`visualizer_render.v` 将其画成 32 根柱。
因此一个频带内的多个峰已经合并，无法从这些柱子反推出 32 个独立分量。
以 B4 的理想中心频率估算，32 个分量只占约 **15 个不同频带**，实际还会有窗函数泄漏。
升高音区不能解除这种频带合并。

本次按约束不修改 HDMI。HDMI 可观察到测试音频的频带活动，
**不能把“HDMI 有 32 根柱”作为“测到 32 个独立峰”的验收证据**。
若必须在板载 HDMI 上直接数峰，需要另行增加线性频率、足够分辨率的测试显示路径；
这是本次恢复未包含的显示功能。把间距改为 0.75 也不能从根本上解决对数频带合并。

## 复现验证

在仓库根目录：

```powershell
./fpga_music/wip/test_mode/run_tests.ps1
./fpga_music/wip/test_mode/build.ps1
```

本机 Icarus 12 devel 驱动生成文件后以 `0xC0000005` 退出；实际使用
`run_tests.ps1 -DirectBackend`，直接顺序调用同一安装的预处理器与编译器，
各自返回码均须为 0，再运行 vvp。不以“输出文件存在”掩盖编译错误。
整机编译引入 Gowin 官方 `simlib/gw5a/prim_sim.v`，另指定 GSR 根模块，
不改 RTL，也不把原语黑盒化。原语库存在无敏感项的组合块告警，整机只做展开、不运行。

验证覆盖：

- 原 `sim/tb_test_mode_control.v`（HOLD_CYCLES=50）：单键、50 拍触发、持续锁存、释放、退出。
- 新 `sim/tb_test_timbre.v`：全部 32 个分量的 valid/count/ratio/level/decay/phase，
  钢琴 31 路、自定义 8 路、无效音色 7，以及强制 frame_timbre=6 的 trim。
- 从综合清单抽取全部 .v 文件，Icarus Verilog-2005 整机展开。
- `wip/test_mode/tb_test_audio.v`：未修改的四上下文引擎单音输出，
  562.5 Hz 基音，舍弃起音 512 帧，分析声部 0 的后续 4096 帧；检查忙超时、overrun、未知值。
  `check_spectrum.cjs` 对 PCM 做 FFT，检查 32 个预期峰、幅度一致性、额外谱峰和削顶。
  这是 RTL 音频验证，不是实体板卡或 HDMI 验证。

音频 FFT 取自共享引擎声部 0，尚未经过整机混音与主音量。
现有整机混音仍固定除以 VOICE_COUNT=32，单音进入 HDMI/音频后幅度会进一步降低；
本次不修改混音增益。音源 FFT 的绝对幅度不能直接当成 HDMI 峰高。

综合/布局布线结果与频谱数值见 `../wip/test_mode/VALIDATION.md`。
