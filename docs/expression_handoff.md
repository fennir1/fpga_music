# 表情控制交接说明（给顶层负责人）

- 日期：2026-10-28
- 目标：三根滑杆 —— 灵活音色亮度 / 弯音 / 效果湿度；颤音保持现有按钮开关，不改。
- 状态：**RTL 已完成并通过仿真；顶层接线未做；弯音/湿度滑杆硬件未接。**

---

## 1. 新增文件

| 文件 | 作用 |
|---|---|
| `fpga_music/src/bend_freq_word.v` | 给每个声部的 `freq_word` 加弯音比例 |
| `fpga_music/src/controls/performance_controls.v` | 三路滑杆位置 → 亮度 / 弯音 / 湿度，含斜率、死区、冻结 |
| `fpga_music/sim/tb_bend_freq_word.v` | 弯音 TB，PASS |
| `fpga_music/sim/tb_performance_controls.v` | 滑杆映射 TB，PASS |

`src/sources.f` 已加：

```
bend_freq_word.v
controls/performance_controls.v
```

---

## 2. 顶层需要接的线（5 步）

### 2.1 例化 `performance_controls`

滑杆前端还没接好。接好之前先用常量占位，行为和现在完全一致
（亮度 96、湿度 50%、不弯音）：

```verilog
wire [6:0] timbre_pos = 7'd96;   // TODO: 接音色滑杆前端
wire [6:0] bend_pos   = 7'd64;   // TODO: 接弯音滑杆前端
wire [6:0] wet_pos    = 7'd64;   // TODO: 接湿度滑杆前端
wire timbre_valid = 1'b1, bend_valid = 1'b1, wet_valid = 1'b1;
wire freeze = 1'b0;              // TODO: 接 test_mode

wire [6:0]        brightness;
wire signed [15:0] bend_q15;
wire [6:0]        fx_wet_position;
wire              fx_wet_valid, fx_wet_strobe;

performance_controls u_performance (
    .clk(sys_clk), .rst_n(audio_rst_n), .freeze(freeze),
    .timbre_pos(timbre_pos), .timbre_valid(timbre_valid),
    .bend_pos(bend_pos),     .bend_valid(bend_valid),
    .wet_pos(wet_pos),       .wet_valid(wet_valid),
    .brightness(brightness), .bend_q15(bend_q15),
    .fx_wet_position(fx_wet_position),
    .fx_wet_valid(fx_wet_valid),
    .fx_wet_strobe(fx_wet_strobe)
);
```

### 2.2 弯音：插在 `note_to_freq_word` 和引擎之间

`top.v` 现在有 `voice_freq_words`（每个声部 32 位）。新增一条总线：

```verilog
wire [VOICE_COUNT*32-1:0] voice_freq_words_bent;
generate
    for (voice_index=0; voice_index<VOICE_COUNT; voice_index=voice_index+1) begin : g_bend
        bend_freq_word u_bend (
            .clk(sys_clk), .rst_n(audio_rst_n),
            .base_freq_word(voice_freq_words[voice_index*32 +: 32]),
            .bend_q15(bend_q15),
            .bent_freq_word(voice_freq_words_bent[voice_index*32 +: 32])
        );
    end
endgenerate
```

然后 `u_engine` 的 `.freq_words(voice_freq_words)` 改成 `.freq_words(voice_freq_words_bent)`。

**已确认**：`instrument_voice_shared.v:337` 每个采样帧都会重新锁存 `freq_words`
（`snap_freq <= freq_words`），所以按住不放的音也会实时弯音，不需要改引擎。

### 2.3 灵活音色亮度

`top.v:214`：

```verilog
.custom_brightness(CUSTOM_BRIGHTNESS)   // 改成
.custom_brightness(brightness)
```

注意：`custom_brightness` **只影响音色 5（灵活音色）**，其他音色忽略这根滑杆。

### 2.4 效果湿度

`top.v:330-332` 现在是固定值：

```verilog
.fx_wet_position(7'd64),
.fx_wet_valid(1'b1),
.fx_wet_strobe(vibrato_valid)
```

改成：

```verilog
.fx_wet_position(fx_wet_position),
.fx_wet_valid(fx_wet_valid),
.fx_wet_strobe(fx_wet_strobe)
```

`fx_wet_control` 内部已经有 43 ms 满量程的平滑，不需要额外处理。

### 2.5 测试模式冻结

测试模式接线完成后，把 `performance_controls.freeze` 接 `test_mode`。
冻结时弯音归零、湿度归零，亮度保持不动（测试音色 6 不响应亮度）。

---

## 3. 滑杆前端（还没做）

现状：

- 音色滑杆：已接线（具体引脚由硬件同学确认）；
- 弯音、湿度滑杆：**还没接**；
- 板子原理图里 `ADC CONN.` J11 只引出两路差分 ADC：`ADCT`（N9/N10）、`ADCV`（M9/L10）。

三根滑杆的方案：

1. 推荐：74HC4051 之类 3 选 1 模拟 mux，汇到一路 ADC，FPGA 出 2 根选择线；
2. 或者两根直连 ADCT/ADCV，第三根再想办法。

数字侧可以直接复用 `滑杆传感器/slider_driver.v`（输出 `position[6:0]`、
`control_strobe`、`control_valid`），每路一份；mux 选择/轮询逻辑等硬件定下来再写。

**已知问题**：`滑杆传感器/slider_test_top.v` 引用的 `slider_report` 不在仓库里，
该文件目前编译不过；只复用 `slider_driver/sampler/process/adc` 的话不受影响。

---

## 4. 资源与时序预期

| 改动 | DSP | LUT | 延迟 |
|---|---|---|---|
| 弯音（每声部 1 个 25×16 乘法） | +4 | ~400 | 1 拍 = 20 ns |
| performance_controls | 0 | ~300 | 0 |
| 亮度 / 湿度 | 0 | 0（现成逻辑，只改接线） | 0 |

- 预计 DSP 64.5 → 约 69（/298），LUT 增加 < 1000；
- 弯音是引擎之外新增的一条短路径（查表 → 乘法 → 加法 → 寄存器），
  不在现有 52.9 MHz 关键路径上；**但接线后必须重跑 PnR 确认 slack**；
- 弯音斜率满量程约 20 ms，滑杆更新 5 ms，演奏手感足够；
- 不增加触摸→发声的延迟（弯音不在这条链路上）。

---

## 5. 仿真命令与结果

在 `fpga_music/` 下：

```bash
iverilog -g2005 -s tb_bend_freq_word -o tb_bend.vvp \
    sim/tb_bend_freq_word.v src/bend_freq_word.v && vvp tb_bend.vvp

iverilog -g2005 -s tb_performance_controls -o tb_perf.vvp \
    sim/tb_performance_controls.v src/controls/performance_controls.v && vvp tb_perf.vvp
```

结果：

- `PASS: bend_freq_word`（0 / +4014 / -4014 / 低音 / 高音 / 半弯）；
- `PASS: performance_controls`（中点、正负满弯、死区、invalid 保持、
  冻结、湿度恢复与保持、亮度跟随、200 Hz strobe）。

整机编译：

```bash
cd src && iverilog -g2005 -s top -o top.vvp -f sources.f
```

---

## 6. 现场演示提示

- 音色必须在**音色 5（灵活音色）**时，亮度滑杆才有效；
- 弯音滑杆中点附近有 ±2 的死区，回中不会跑音；
- 效果湿度滑杆在效果器关闭时听不出变化，先按 AB13 打开一种效果；
- 测试模式下三根滑杆不会污染频谱（弯音/湿度冻结，测试音色不受亮度影响）。
