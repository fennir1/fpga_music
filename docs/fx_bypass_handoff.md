# 效果器双键（类型 + 旁通）交接说明

- 更新：2026-10-29
- 改动文件：
  - `fx_v2/rtl/effect_control_v2.v`
  - `fx_v2/rtl/audio_effects_v2.v`
  - `fx_v2/sim/tb_fx_v2.v`、`fx_v2/sim/tb_fx_preview.v`（适配新端口）
  - `fpga_music/sim/tb_effect_control_v2.v`（新增）
  - `fx_v2/README.md`（模式说明）
- **未提交、未接 top**：等硬件确认后由负责 top 的队友接线。

## 1. 行为

两个键，各管一件事：

| 键 | 端口 | 作用 |
|---|---|---|
| 类型键 | `next_event` | 延迟(1) → 混响(2) → 合唱(3) → 延迟(1)，**不含 OFF** |
| 旁通键 | `bypass_toggle` | 干声(0) ⇄ 当前选中的效果 |

- 复位：`selected_mode=REVERB`、`bypass=1`（干声）。第一次按旁通键出来的是混响。
- 旁通时按类型键：只改选中项，不发声；再按旁通键才把选中的效果推上来。
- 效果开着时按类型键：直接切下一个效果，不经过干声。
- 切档仍走原来的 `wet=0` 提交机制，无爆音；湿声淡出/淡入约 21 ms（top 现在固定 50% 湿度）。

常见操作：

| 想做的事 | 操作 |
|---|---|
| 干声 → 混响 | 旁通键 1 下（若上次选的就是混响） |
| 混响 → 干声 | 旁通键 1 下 |
| 延迟 → 混响 | 类型键 1 下 |
| 旁通时预选 | 类型键若干下，无声；再按旁通键 |

## 2. `top.v` 接线

> **2026-10-29 已接线**：下面这段已经落进 `top.v`，引脚定为 **T20（PMOD0_IO1）**。
> 和 AB13 等按键保持一致——内部下拉、按下为高，所以按钮一端接 T20、另一端接 **3.3 V**。
> 接线后再综合，`u_mode_control` / `u_fx_button` 不应再出现在 `swept in optimizing` 里。

新增一个顶层端口：

```verilog
input wire button_fx_bypass_s,
```

新增一根线和第二个 `button_event`：

```verilog
wire fx_bypass_event;

button_event #(
    .DEBOUNCE_CYCLES(250000),
    .PRESSED_LEVEL(1'b1)          // 与本板其它按键一致：内部下拉，按下为高
) u_fx_bypass_button (
    .clk(sys_clk), .rst_n(audio_rst_n),
    .button_in(button_fx_bypass_s),
    .held(), .press_event(fx_bypass_event), .release_event()
);
```

`audio_effects_v2` 例化增加一根线：

```verilog
.next_event(fx_next_event),
.bypass_toggle(fx_bypass_event),
```

原来的 `u_fx_button`（AB13）继续当类型键，不需要改。`top.v` 里
`// Effects-mode key: off -> delay -> reverb -> chorus -> off.` 这行注释要改成：

```text
// Effects: type key cycles delay -> reverb -> chorus; bypass key = dry <-> effect.
```

## 3. `.cst`

```tcl
IO_LOC  "button_fx_bypass_s" T20;   // PMOD0_IO1，排针第 19 脚
IO_PORT "button_fx_bypass_s" IO_TYPE=LVCMOS33 PULL_MODE=DOWN BANK_VCCIO=3.3;
```

T20 是 `BANK4_T20_IOB102B`，只和 `SDRAM1_~CS`、`CAM0_D5` 复用，本项目两个都没用。
线长时在 IO 对地加 100 nF。

## 4. 为什么之前按 FX 键没反应

`top.v` 没接 `bypass_toggle` 时，综合工具把未连接输入当常量 0：

- `bypass` 永远停在复位值 1 → `request_now` 恒 0 → `effect_mode` 恒 0；
- 整条效果链被折叠成直通，`u_mode_control`、`u_fx_button`、所有 `delay_line_li`
  都被 `swept in optimizing`；
- 上板表现就是 FX 键按了没反应。

`2026-10-29 17:08` 那份 bitstream 就是这个状态，**它的 0.003 ns slack 和 35% 资源都不含效果器**。
接回旁通键后必须重跑 PnR，届时时序才是真的。

## 5. 验证

新增 `fpga_music/sim/tb_effect_control_v2.v`，覆盖：

- 复位干声、选中混响；
- 第一次旁通 → 混响；
- 类型键切档要等 `wet=0`；
- 旁通时类型键只预选、不出声；
- 旁通 → 预选效果；
- 类型循环 混响→合唱→延迟→混响；
- 快速连按旁通不锁死；
- `effect_ready=0` 时 `wet_mute` 保持。

运行：

```powershell
cd fpga_music\sim
iverilog -g2005 -s tb_effect_control_v2 -o tb_fx_ctrl.vvp `
    tb_effect_control_v2.v ..\..\fx_v2\rtl\effect_control_v2.v
vvp tb_fx_ctrl.vvp
```

当前结果：`ALL EFFECT_CONTROL_V2 TESTS PASSED`。

fx_v2 自己的回归（`fx_v2/sim/run.ps1`）已适配新端口；`select_effect` 会先按旁通再按类型键选到目标效果。

## 6. 注意命名

`test_mode_control.v` 里已经有一个输出叫 `fx_bypass`（测试模式强制干声）。那是**另一条路径**，和这里的旁通键不是一回事。接线时不要把它和 `fx_bypass_event` 混在一起；测试模式仍然通过 `fx_wet_position=0` 强制干声。
