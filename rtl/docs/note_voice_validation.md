# 音符查表与单音方波验证记录

日期：2026-10-11。

## 功能与接口

`note_voice_top` 连接 `note_to_freq_word` 与 `single_voice_square`：

```text
note_id（0..127）→ 音符查表 → freq_word（32位步长）→ 单音方波 → sample_out（16位有符号PCM）
```

查表按 48 kHz 音频采样率、32 位相位、A4=440 Hz、十二平均律生成。
69 对应 A4，81 对应 A5。note_id=0 也是一个音符，静音由 note_gate 控制。
velocity 范围 0..127，幅度为 velocity×256。每次有效 sample_ce 更新一个样本；sample_valid 表示样本更新。
当前接口约定仍待团队确认；实际采样率变化时必须重新生成步长表。

## 已完成验证

- 独立音符查表测试：0..127 音符输出、单调性及仿真 X/Z 默认值检查通过。
- 联合仿真：复位、初始静音、音符69/81/60、保持发声时改变音高、独立改变力度、关音清零、采样有效及样本保持检查通过。
- 69 的步长为 39370534，力度32时幅度 ±8192；81 的步长为 78741067，力度96时幅度 ±24576。
- 用户已自行运行联合仿真，终端显示 `ALL JOINT CHECKS PASSED`，并在 GTKWave 查看音高和力度独立变化。
- 高云联合综合通过，顶层 `note_voice_top`，目标 GW5AST-LV138PG484AC1/I0，Device Version B；工具 V1.9.12.04。用户报告无警告。
- 综合资源：288 LUT、32 ALU、41 FF、0 Latch、0 BSRAM；Logic 与 Register 利用率均小于1%。

仿真采用加速采样，一个测试 tick 代表一个音频样本。VCD 时间轴不是实际48 kHz音频的时间轴，不能据此直接换算真实音高。

## 队友复现联合仿真

保持仓库目录 `rtl/`、`sim/joint/` 和 `docs/`，安装 Icarus Verilog。
在仓库根目录执行（iverilog、vvp 已加入 PATH 时）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\sim\joint\run.ps1
```

也可以明确指定本机工具路径：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\sim\joint\run.ps1 -Iverilog 'C:\iverilog\bin\iverilog.exe' -Vvp 'C:\iverilog\bin\vvp.exe'
```

输出在 `sim/joint/build/`，通过后显示 `JOINT SIMULATION PASSED`。
GTKWave打开其中 joint.vcd；note_id、freq_word_debug、velocity使用无符号十进制，sample_out使用有符号十进制。

高云综合只添加 `rtl/` 下三个文件，顶层设为 `note_voice_top`，不添加 tb_note_voice.v。

## 尚未完成

布局布线、实际时钟下的时序检查、上板和DAC输出测试。
当前方波原型未包含ADSR、第二种音色、真实传感器读取或多声部混音。
这些验证结果不代表完整系统已经完成。
