# 超声波氛围钟声 · 交接说明

- 更新：2026-10-29
- 相关文件：
  - `fpga_music/src/ambient/distance_trigger.v`
  - `fpga_music/src/ambient/ambient_voice.v`
  - `fpga_music/sim/tb_distance_trigger.v`
  - `fpga_music/sim/tb_ambient_voice.v`
  - `fpga_music/sim/raw_to_wav.ps1`
- 试听素材（本地生成，不进仓库）：`fpga_music/sim/ambient_bell.wav`

## 1. 结论先说

超声波**不做空气鼓**，做**氛围钟声**：

- 手/物体进入 20 cm 内 → 响一声钟；
- 离开 25 cm 外才重新武装，避免在阈值附近反复响；
- 两次发声至少间隔 400 ms；
- 钟声是独立单声部，不占 `music_voice_allocator` 的 4 个音符；
- 不参与“按键 → 出声 ≤10 ms”的指标，因为它不是演奏控制，是环境音效。

引脚还没接，所以这次交付的是**全部与引脚无关的部分**：RTL、自检测试、可试听的 WAV、顶层接线配方。
剩下只有两行 `.cst` 和一个顶层例化，等引脚确定后 10 分钟能接完。

## 2. 为什么不做空气鼓（给队友的解释）

HC-SR04 一次测量 = 10 Hz（`PERIOD_US=100000`），从 Trig 到拿到结果还要等回波，
最坏 40 ms 超时；人手打鼓点的时序容差大约 20–30 ms。也就是说：

- 采样率 10 Hz，鼓点最快 100 ms 一次，打不了十六分音符；
- 测量本身有 40 ms 量级的窗口，敲击瞬间可能刚好落在两次测量之间；
- 没有力度，只有“有/无遮挡”；
- 波束很宽（约 15°），分不清“敲”和“手停在前面”。

把它写成“打击乐控制器”，现场一测延迟就会暴露，反而丢分。
同一份距离数据用来触发长衰减的钟声，就完全不需要毫秒级时序，听感也合理。

## 3. 已经完成的模块

### 3.1 `distance_trigger.v`

纯逻辑，输入是 `distance_process` 的输出，不碰引脚：

| 端口 | 说明 |
|---|---|
| `measurement_done` | 接 `distance_process.sample_done`，单周期脉冲 |
| `valid` | 接 `distance_process.valid`，坏数据直接忽略 |
| `distance_mm` | 建议接 `distance_process.filtered_mm` |
| `trigger` | 单周期脉冲，接 `ambient_voice.trigger` |
| `armed` | 调试/灯效可用 |

参数：`TRIGGER_MM=200`、`REARM_MM=250`、`REFRACTORY_US=400000`（0.4 s）。
回差 50 mm，静默期 0.4 s。

### 3.2 `ambient_voice.v`

- 7 个模态分音，f0 = 98 Hz（G2）：
  `0.50 / 1.00 / 1.19 / 1.50 / 2.00 / 2.51 / 3.01`
- 每个分音独立的 32 位指数包络，衰减时间常数 `2^shift` 个采样；
- 一小段白噪声做击弦起音；
- 7 个分音**共用一份 `sine_rom`**，每个 48 kHz 采样用 9 个时钟依次算完，
  不会复制 7 份正弦表；
- 无任何预录 PCM，符合比赛“纯实时合成”要求；
- 输出 16 位有符号，内部有饱和，不会因为叠加而回绕。

接口：

```verilog
ambient_voice #(
    .SAMPLE_HZ(48000),
    .GAIN_Q15(16'd8192)      // 0.25；觉得钟声压过主音色就改成 16'd5898 (0.18)
) u_bell (
    .clk(sys_clk),
    .rst_n(audio_rst_n),
    .sample_ce(sample_ce),   // 顶层 DAC 输出的 48 kHz 使能
    .trigger(bell_trigger),
    .sample(bell_sample),
    .active()
);
```

- 重触发会从头再敲一次，上一声的尾音被截断；
- `sample_ce` 周期必须 ≥12 个 `clk`（48 kHz 时是 1041 个，远大于 12）。

## 4. 顶层怎么接（给负责 top 的队友）

### 4.1 新端口

```verilog
input  wire ultrasonic_echo,
output wire ultrasonic_trig,
```

### 4.2 例化传感器链

`hcsr04_driver.v`、`distance_process.v`、`unsigned_divider.v` 现在在仓库根目录的
`超声波测距/` 下。二选一：

1. 把它们复制到 `fpga_music/src/ambient/`；
2. 或在 `sources.f` 里加相对路径：
   `../../超声波测距/hcsr04_driver.v`、`../../超声波测距/distance_process.v`、
   `../../超声波测距/unsigned_divider.v`。

推荐第 1 种，避免中文路径在不同工具链下的问题。

```verilog
wire        ultrasonic_done, ultrasonic_valid, ultrasonic_echo_level;
wire [2:0]  ultrasonic_measured_status, ultrasonic_status;
wire [15:0] ultrasonic_us, ultrasonic_mm, ultrasonic_filtered;
wire [6:0]  ultrasonic_target, ultrasonic_control;
wire [15:0] ultrasonic_samples, ultrasonic_bad;
wire        bell_trigger;

hcsr04_driver #(
    .CLK_HZ(50_000_000), .PERIOD_US(100_000),
    .TIMEOUT_US(40_000), .QUIET_US(200)
) u_ultrasonic_driver (
    .clk(sys_clk), .rst_n(audio_rst_n),
    .echo_async(ultrasonic_echo), .trig(ultrasonic_trig),
    .sample_done(ultrasonic_done),
    .echo_us(ultrasonic_us),
    .status(ultrasonic_measured_status),
    .echo_level(ultrasonic_echo_level)
);

distance_process #(
    .CLK_HZ(50_000_000), .NEAR_MM(100), .FAR_MM(600),
    .SLEW_US(5000)
) u_ultrasonic_process (
    .clk(sys_clk), .rst_n(audio_rst_n),
    .measurement_done(ultrasonic_done),
    .measured_us(ultrasonic_us),
    .measured_status(ultrasonic_measured_status),
    .sample_done(), .valid(ultrasonic_valid), .status(ultrasonic_status),
    .echo_us(), .distance_mm(ultrasonic_mm),
    .filtered_mm(ultrasonic_filtered),
    .target(ultrasonic_target), .control(ultrasonic_control),
    .samples(ultrasonic_samples), .bad_samples(ultrasonic_bad)
);

distance_trigger #(
    .CLK_HZ(50_000_000),
    .TRIGGER_MM(16'd200),
    .REARM_MM(16'd250),
    .REFRACTORY_US(400_000)
) u_bell_trigger (
    .clk(sys_clk), .rst_n(audio_rst_n),
    .measurement_done(ultrasonic_done),
    .valid(ultrasonic_valid),
    .distance_mm(ultrasonic_filtered),
    .trigger(bell_trigger),
    .armed()
);
```

`distance_process` 的 `control` 仍然保留（0..127，近=127），但**不要接混响湿度**。
湿度滑杆已经由 `performance_controls` 管；两路同时改湿度会互相打架。

### 4.3 钟声与主音色混合

放在颤音之后、效果器之前。这样钟声不会被弯音/颤音改变音高，又能吃到混响/延迟：

```verilog
wire signed [15:0] bell_sample;
ambient_voice #(
    .SAMPLE_HZ(48000),
    .GAIN_Q15(16'd8192)
) u_bell (
    .clk(sys_clk), .rst_n(audio_rst_n),
    .sample_ce(sample_ce),
    .trigger(bell_trigger),
    .sample(bell_sample),
    .active()
);

// 17 位相加后饱和回 16 位，避免和主音色同时到峰值时回绕。
wire signed [16:0] vibrato_plus_bell =
    $signed({vibrato_sample[15], vibrato_sample}) +
    $signed({bell_sample[15], bell_sample});
wire signed [15:0] mixed_with_bell =
    (vibrato_plus_bell > 17'sd32767)  ? 16'sd32767 :
    (vibrato_plus_bell < -17'sd32768) ? -16'sd32768 :
    vibrato_plus_bell[15:0];
```

然后把 `u_effects` 的两个输入改成：

```verilog
.audio_in_l(mixed_with_bell),
.audio_in_r(mixed_with_bell),
```

`sample_en` 仍然是 `vibrato_valid`，不需要再加握手。`bell_sample` 每个 48 kHz
周期更新一次，和 `vibrato_valid` 同频，差几个时钟不影响听感。

### 4.4 引脚与 `.cst`（等队友确认后填）

HC-SR04 四根线：VCC / Trig / Echo / GND。

- VCC 接 **5 V**，GND 与 FPGA 共地；
- Trig 是 FPGA 输出，3.3 V 可以直接驱动；
- **Echo 是 5 V 输出，必须分压后再进 FPGA**。例如 1 kΩ 串联 + 2 kΩ 下拉，
  5 V × 2/3 = 3.33 V。不要直接接；
- 不要占用 J13 上计划给 12 路 FSR 的引脚；
- 确认所用 bank 的 IO 电压是 3.3 V。

`.cst` 模板（把 `<ball>` 换成实际 FPGA 球号）：

```tcl
IO_LOC  "ultrasonic_trig" <ball>;
IO_PORT "ultrasonic_trig" IO_TYPE=LVCMOS33;
IO_LOC  "ultrasonic_echo" <ball>;
IO_PORT "ultrasonic_echo" IO_TYPE=LVCMOS33;
```

在引脚确定之前，**不要**在 top 里例化这两个模块，否则综合会因为
未约束端口报错或随机分配引脚。

## 5. 已验证内容

```text
tb_distance_trigger: PASS
  远距离不触发 / 近距离触发 / 静默期抑制 / 回差 250 / 坏数据忽略 / 单周期脉冲

tb_ambient_voice: PASS
  peak_first=13633, peak_second=13633, peak_neg=-11627
  触发前严格为 0；6 s 时第一声已衰减到 |sample| < 2000；重触发正常
```

频谱检查（触发后 0.5 s 窗口）在 49 / 98 / 116.6 / 147 / 196 / 246 / 295 Hz
都有峰，说明 7 个分音和共用查表时序正确。

重新跑：

```powershell
cd fpga_music\sim

iverilog -g2005 -s tb_distance_trigger -o tb_dt.vvp `
    tb_distance_trigger.v ..\src\ambient\distance_trigger.v
vvp tb_dt.vvp

iverilog -g2005 -s tb_ambient_voice -o tb_av.vvp `
    tb_ambient_voice.v ..\src\ambient\ambient_voice.v ..\src\sine_rom.v
vvp tb_av.vvp

powershell -ExecutionPolicy Bypass -File .\raw_to_wav.ps1
```

`ambient_bell.wav` 是 7.5 s：0.5 s 第一声，6.0 s 第二声，用来听衰减和重触发。
`.vvp/.raw/.wav` 已加入 `.gitignore`，不会误提交。

## 6. 资源与时序影响

- 新增 1 份 `sine_rom` 表（约 0.5k LUT4）、2 个乘法器（2 DSP）、
  约 500 个寄存器；
- 估计整机 +1～1.5k LUT，当前 12,492/138,240，余量足够；
- 钟声序列每个 48 kHz 周期只占 9 个 50 MHz 时钟（约 0.9% 的时间），
  和主合成器、传感器状态机没有共享组合路径；
- 唯一新增的组合逻辑是效果器前的一个 17 位加法 + 饱和，延迟约几 ns；
- 接完必须重跑 PnR，看 slack 是否仍为正（当前 +1.085 ns）。

## 7. 上板顺序

1. 先单独测传感器：用队友的 `超声波测距/hcsr04_test_top.v` 和 UART，
   115200 下看 `MM=` 是否随手掌距离变化。引脚、分压、共地都在这一步确认。
2. 再把两个新端口加进 top，按第 4 节接线，综合 + PnR。
3. 上板：手进入 20 cm → 钟声；停在 20 cm 内不会连续响；
   退到 25 cm 外再靠近 → 再响一声。
4. 和主音色一起演奏，确认钟声不盖过按键音；必要时把 `GAIN_Q15`
   从 8192 降到 5898（0.18）或 4915（0.15）。

## 8. 演示/报告怎么写

- 定位：**无接触氛围音效**，不是打击乐控制器，也不是第三演奏维度；
- 一句话：超声波测距以 10 Hz 更新，进入 20 cm 触发一次模态合成的钟声，
  带 50 mm 回差和 400 ms 静默期；钟声与主合成器并行，不占复音数；
- 合规点：钟声是实时模态合成（7 个正弦分音 + 噪声击弦），
  没有预录 PCM，和主音源一样由 RTL 计算；
- 指标：按键 → 出声的 ≤10 ms 不受影响，因为钟声不在这条通路上；
  不要把钟声的触发延迟写进演奏延迟指标。

## 9. 还没做的

- [ ] 实际引脚与 `.cst`（等队友接线后填两行）
- [ ] 上板验证、真实触发距离校准（200/250 mm 可按现场调整）
- [ ] top 例化与整机 PnR
- [ ] 如需在 UART 状态里显示距离/触发次数，再扩 `music_status_report`
