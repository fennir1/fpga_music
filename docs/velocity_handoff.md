# 力度（velocity）交接说明

- 日期：2026-10-28
- 目标：把压力传感器接成第三个表情维度（力度动态）
- 状态：**数字骨架已完成并通过仿真；ADC 前端、标定、顶层接线未做。**

---

## 1. 文件

| 文件 | 状态 |
|---|---|
| `fpga_music/src/controls/velocity_bank.v` | 新增，12 路起音捕获 + 延迟门输出 |
| `fpga_music/sim/tb_velocity_bank.v` | 新增，PASS |
| `note_velocity_capture.v`（仓库根目录） | 已有（10-26），每键一份，被 bank 例化 |
| `pressure_to_velocity.v` / `pressure_adc_driver.v` | 已有（10-26），未接 top |
| `pressure_test_top.v` / `pressure_report.v` | 已有（10-26），单键 + UART 联调用 |

`fpga_music/src/sources.f` 已加：

```
../../note_velocity_capture.v
controls/velocity_bank.v
```

---

## 2. 顶层接线（`top.v`，由顶层负责人修改）

### 2.1 例化 bank

接在 `touch_note_mapper` 和 `music_voice_allocator` 之间。传感器接好之前，
先用安全模式参数（`CAPTURE_CYCLES=1`、`PRE_CAPTURE_CYCLES=0`），行为与现在一致：

```verilog
wire [11:0] key_gate_v, key_on_v;
wire [11:0] capture_busy, velocity_fallback;
wire [83:0] key_velocities_v;
wire        velocity_event;

velocity_bank #(
    .KEYS(12),
    // 传感器没接时先用 1/0；接好后改成 CLK_HZ/500 和 CLK_HZ/500（各 2 ms）
    .CAPTURE_CYCLES(1),
    .PRE_CAPTURE_CYCLES(0),
    .DEFAULT_VELOCITY(FIXED_VELOCITY),
    .MIN_VELOCITY(7'd1)
) u_velocity_bank (
    .clk(sys_clk), .rst_n(audio_rst_n),
    .key_gate_in(key_gate), .key_on_in(key_on),
    // 暂时没有传感器：valid 全 0，每个音用默认 96
    .pressure_value({12{7'd0}}),
    .pressure_valid(12'd0),
    .pressure_updated(12'd0),
    .key_gate_out(key_gate_v), .key_on_out(key_on_v),
    .event_valid(velocity_event), .key_velocities(key_velocities_v),
    .capture_busy(capture_busy), .fallback_used(velocity_fallback)
);
```

### 2.2 分配器改接 bank 的输出

`top.v:156-173`，只改四根线：

```verilog
.event_valid(velocity_event),        // 原来是 key_event_valid
.key_gate(key_gate_v),               // 原来是 key_gate
.key_on(key_on_v & octave_note_valid),
.key_notes(octave_key_notes),        // 不变
.key_velocities(key_velocities_v),   // 原来是 key_velocities
```

`key_event_valid` 之后没人用，可以留着给状态灯/UART。

**必须成组替换**：分配器是按 `event_valid` 那一拍整批锁存 `key_gate` 和
`key_velocities` 的。门用新的、事件用旧的（或反过来），会出现"门开了但力度是旧的"。

### 2.3 传感器接好以后

**单路 FSR（整块压力垫）**——最简单，所有键共享一个力度：

```verilog
wire [6:0] pressure_velocity;
wire       pressure_valid, pressure_updated;   // 来自 pressure_adc_driver

.pressure_value({12{pressure_velocity}}),
.pressure_valid({12{pressure_valid}}),
.pressure_updated({12{pressure_updated}}),
```

同时把 `CAPTURE_CYCLES` / `PRE_CAPTURE_CYCLES` 改成 `CLK_HZ/500`。

**每键一个 FSR**——需要 12 份 `pressure_to_velocity`，`pressure_value` 按
`{v11, v10, ..., v0}` 拼接，`valid/updated` 同理。

---

## 3. 这一级做了什么（行为约定）

1. 每个键独立捕获：按下后开一个 2 ms 窗口，取窗口内压力峰值为该音力度。
2. 窗口内松手 → 取消，这个音不发。
3. 窗口内没有任何有效样本 → 力度用 `DEFAULT_VELOCITY`（96），并置
   `fallback_used` 供调试。
4. 锁定后按住期间力度不再变化（没有 aftertouch）。
5. **门被推迟到窗口结束才放行**，所以发声延迟增加 2 ms。原因：引擎每帧都
   直接用 velocity 当增益（`instrument_voice_shared.v:352`），先响再改会听到
   音量跳变。
6. 安全模式下（`CAPTURE_CYCLES=1`）只多 1 拍延迟，所有音力度 96。

---

## 4. 标定（等实测数据）

当前 `pressure_adc_driver.v` 的参数全是占位值：

| 参数 | 当前值 | 怎么定 |
|---|---|---|
| `RAW_ZERO` | 0 | 空载读数 + 少量余量 |
| `RAW_FULL` | 2047 | 正常按到底的读数（14 位 ADC 满量程 16383） |
| `PRESS_THRESHOLD` | 32 | 约为量程的 3–5%，低于它算没按 |
| `RELEASE_THRESHOLD` | 16 | 取 `PRESS_THRESHOLD` 的一半 |
| `REVERSE` | 0 | 若按得越重读数越小，置 1 |

步骤：上板跑 `pressure_test_top`，UART 115200，记录空载 / 正常按 / 按到底
三档的 `raw_value`，填回参数，再用 `filtered_value` 复核迟滞区间。

**注意**：`RAW_FULL=2047` 是 11 位量级，而 ADC 是 14 位。若实测满按超过
2047，力度会在 2047 处饱和，上半段动态范围丢失。

---

## 5. 还需要补的（按依赖顺序）

1. **ADC 前端**（等硬件）：
   - 1 路 FSR：直接复用 `pressure_adc_driver`；
   - 12 路 FSR：需要 12:1 mux + 通道轮询。现有 `slider_sampler` 每路约
     1.04 ms（其中 GAP 1 ms），12 路一轮 12.5 ms，赶不上 2 ms 捕获窗口。
     需要把 GAP 压到 10–50 µs，并在"新键按下"时插队采样。
2. **标定**：第 4 节的四个参数。
3. **顶层接线**：第 2 节。
4. **上板验证**：轻/中/重三档听感 + `fallback_used` 计数应为 0。
5. **PnR**：12 路捕获约 +1500–2000 LUT、0 DSP，接线后复测 slack。

---

## 6. 仿真

```bash
iverilog -g2005 -s tb_velocity_bank -o tb_vb.vvp \
    fpga_music/sim/tb_velocity_bank.v \
    fpga_music/src/controls/velocity_bank.v \
    note_velocity_capture.v && vvp tb_vb.vvp
```

结果：`PASS: velocity_bank`，覆盖窗口峰值、0 压力钳到 1、无样本默认 96、
窗口内松手取消、双键同时按下、pre-capture 种子。
