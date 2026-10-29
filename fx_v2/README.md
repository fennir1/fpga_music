# fx_v2 — 效果器沙盒（延迟 / FDN 混响 / 合唱）

这个目录是独立的效果器升级沙盒，**没有修改 `top.v`、`main` 分支或任何 v1 效果器文件**。先在 PC 上用 Icarus Verilog 跑通、听感/指标通过，再考虑接进主工程。

当前 v2 已经包含：

- 立体声 ping-pong 延迟；
- 8 线 FDN 混响；
- 立体声正交合唱（每个声道两个声部）；
- 关闭 / 延迟 / 混响 / 合唱四模式切换；
- 独立效果器滑杆控 dry/wet；
- 模式切换时先把湿声淡出，再提交新模式，避免爆音。

## 1. 为什么旧效果器听不出来

旧版 `audio_reverb.v` 的主要问题不是“算法名字不够高级”，而是信号在进入混响前被压得太狠：

- 梳状延迟写入系数只有 `64/256 = 0.25`；
- 4 条梳状延迟输出又做了 `>>> 2` 平均；
- 湿声上限只有 50%（`wet_gain_q8` 最大 128/256）；
- 单声道 DAC 路径，左右完全一样；
- 没有预延迟、输入扩散和慢速调制；
- 4 条梳状 + 2 条全通，回声密度低，尾巴容易金属味。

实测旧混响脉冲峰值只有输入的 3.5%（约 −29 dB），所以即使推到 50% 湿声也很弱。

## 2. 信号流

```text
stereo dry ────────────────────────────────────────────────► mix ─► stereo out
stereo dry ─► ping-pong delay ───────────────► wet latch ────┘
stereo dry ─► predelay ─► allpass ─► 8-line FDN ─► wet latch ┘
stereo dry ─► quadrature chorus ─────────────► wet latch ────┘
```

三个效果引擎**一直运行**。切换模式时只切换湿声来源，不需要重新启动引擎，因此不会出现“刚切过去还没准备好”的空档；旧湿声淡出到 0 之后才提交新模式，避免两套尾音叠加或爆音。

## 3. 三个效果

### 3.1 Ping-pong 延迟 `audio_delay_v2.v`

```text
mono = (dry_l + dry_r) / 2
left_line_in  = mono * 0.781 + 0.547 * lowpass(right_line_out)
right_line_in = left_line_out
```

- 延迟 14400 采样 = **300 ms** @ 48 kHz；
- 输入先出现在左声道，300 ms 后出现在右声道，再交叉回来，形成 ping-pong；
- 反馈路径有一阶高频阻尼（`DAMPING_Q8 = 160`），重复几次后高频自然变暗；
- 反馈和饱和到 16 bit，满幅输入也不会在环路里溢出；
- 延迟线用 `delay_line_li`，带线性插值，后续想加调制也方便。

实测脉冲：左声道 300 ms 处 15625/20000（78.1%），右声道 600 ms 处 15625，左声道 900 ms 处 5340。

### 3.2 8 线 FDN 混响 `audio_reverb_fdn.v`

FDN 内部：

- 8 条延迟线，长度 997 / 1097 / 1213 / 1289 / 1381 / 1453 / 1531 / 1597 采样；
- 每条线一个一阶高频阻尼（`DAMPING_Q8 = 96`）；
- 8×8 Hadamard 反馈矩阵，用三级快速 Walsh–Hadamard 蝶形实现，只做加减，不耗乘法器；
- 反馈系数 9800–10600（Q15），已经把 `1/√8` 归一化折进去，环路增益 < 1；
- 0.86 Hz 三角 LFO，每线 45° 相位偏移，调制深度 ±15 采样，带线性插值；
- 左声道进 0/2/4/6 线，右声道进 1/3/5/7 线，交替符号、半幅注入；
- 输出取偶数线/奇数线和做 mid/side，立体声相关性约 0.68；
- 预延迟 480 采样（10 ms），左右各两级全通扩散（L: 142/107，R: 379/277）；
- 输出 4× makeup，再做饱和，保证湿声可听且不削顶。

### 3.3 正交合唱 `audio_chorus_v2.v`

四个调制抽头：

```text
左 voice 0:   0°      左 voice 1: 180°
右 voice 0:  90°      右 voice 1: 270°
```

- 同一个三角 LFO，0.629 Hz；
- 左/右相差 90°，同一声道内两个声部反相，立体声相关性降到约 0.59；
- 两个声部基延迟约 11.67 ms / 18.33 ms，调制深度 ±2.0 ms / ±2.67 ms；
- 每个抽头都用线性插值，调制是连续的，不会在整数采样之间跳变；
- 每个声道两个抽头取平均，输出湿声；干湿混合在 wrapper 里做。

## 4. 独立效果器滑杆与模式控制

效果器模块内部**不含 ADC**，只接收已经采样/消抖好的滑杆数据：

```verilog
input wire [6:0] fx_wet_position;  // 0..127
input wire       fx_wet_valid;     // 电平有效
input wire       fx_wet_strobe;    // 单周期更新脉冲
```

映射：

- 0 → 完全干声；
- 127 → 完全湿声（Q8 = 256）；
- 中间线性；
- invalid 时保持上一次目标值；
- 湿声增益每 8 个采样变化 1 个 Q8 码，满量程约 43 ms，避免拉杆时出现 zipper noise；
- 模式切换或效果引擎未 ready 时，`wet_mute` 强制目标为 0，先淡出再切换。

双键：

```text
类型键 next_event     : 延迟(1) -> 混响(2) -> 合唱(3) -> 延迟(1)
旁通键 bypass_toggle  : 干声(0) <-> 当前选中的效果
```

- 复位：选中混响、旁通打开（干声），第一次按旁通键出来的是混响；
- 类型键只在三个效果之间循环，OFF 不在循环里，所以换效果不会先经过干声；
- 旁通时按类型键只改选中项，不发声；再按旁通键才把选中的效果推上来；
- 两个键都只改变 `requested_mode`；`effect_mode` 要等湿声降到 0 才提交。如果淡出期间连续按键，最新请求生效，不排队。

这样效果器滑杆和“灵活音色”滑杆、滑音滑杆互不冲突。

## 5. 文件

仓库里只提交 `rtl/` 下的源码和本 README；`sim/`、`synth/`、`preview/` 是本地验证用的（仿真脚本、Gowin 工程脚本、试听 WAV），不进版本库。下面是完整目录。

```text
fx_v2/
  rtl/
    delay_line_li.v       # 带线性插值的循环延迟线，BRAM 推断友好
    fx_wet_control.v      # 独立滑杆 -> 平滑 wet 系数，支持 mute
    allpass_diff.v        # 单级 Schroeder 全通扩散
    audio_reverb_fdn.v    # 8 线 FDN 混响
    audio_delay_v2.v      # 立体声 ping-pong 延迟
    audio_chorus_v2.v     # 立体声正交合唱
    effect_control_v2.v   # 类型循环 + 旁通 + 淡出/提交
    audio_effects_v2.v    # 立体声 dry/wet 混合 wrapper
  sim/
    tb_fx_v2.v            # 延迟/混响/合唱回归 + 模式切换测试
    tb_fx_preview.v       # 用真实乐句渲染试听
    stimulus.hex          # 440 Hz 测试音
    preview_source.hex    # 3.5 s 乐句
    run.ps1               # 编译 + 运行
    analyze.py            # 指标分析 + 生成 WAV
    make_compare.py       # 把多个效果拼成一个 A/B 试听 WAV
  preview/
    dry.wav
    wet100.wav            # 混响 100%
    wet50.wav             # 混响 50%
    delay50.wav           # 延迟 50%
    chorus50.wav          # 合唱 50%
    effect_compare.wav    # 干声/混响/延迟/合唱对比
    effect_compare_order.txt
```

## 6. 实测结果（Icarus，48 kHz 等效采样率）

混响：

- 脉冲响应峰值：4228 / 20000 = **21.1%**（约 −13.5 dB），出现在 35.9 ms；
- RT60：约 **1.18 s**；
- 440 Hz 正弦，100% 湿声：wet/dry RMS = 0.842（**−1.5 dB**）；
- 湿声左右 RMS 约 2979 / 3136，相关系数 0.676，有立体声宽度。

延迟：

- 左声道第一次回声 300 ms，幅度 15625/20000（78.1%）；
- 右声道第一次回声 600 ms，幅度 15625；
- 左声道第二次回声 900 ms，幅度 5340；
- 无削顶。

合唱：

- 100% 湿声，440 Hz：左/右 RMS 2352 / 2464，峰值 4999；
- 左右相关系数 0.588；
- 两个声部取平均会有约 −3 dB 的天然电平损失，湿声拉满时属于正常现象。

模式切换：

- 在混响湿声拉满时按键切到合唱，湿声先淡出、提交模式、再淡入；
- 切换前后最大样点跳变 1100 / 1018，和混响本身的高频跳变同量级，没有爆音。

试听素材：

- `dry.wav`：干声；
- `wet100.wav` / `wet50.wav`：混响 100% / 50%；
- `delay50.wav`：延迟 50%；
- `chorus50.wav`：合唱 50%。

所有预览均无削顶。纯干声路径与输入逐样本一致（`max abs diff = 0`）。

## 7. 怎么跑

```powershell
cd C:\Users\gzgz5\projects\fpga_music\fx_v2\sim
.\run.ps1                 # 回归：impulse / tone / delay / chorus
.\run.ps1 -Preview        # 渲染乐句：preview_*.txt

C:\Users\gzgz5\anaconda3\python.exe analyze.py
C:\Users\gzgz5\anaconda3\python.exe make_compare.py
```

`analyze.py` 会打印指标，并更新 `../preview/*.wav`。`make_compare.py` 会把干声、混响 50%、延迟 50%、合唱 50%、混响 100% 依次拼成 `../preview/effect_compare.wav`，段间有 0.4 s 静音。

试听顺序建议：先听 `dry.wav`，再听 `wet50.wav`、`delay50.wav`、`chorus50.wav`，最后听 `wet100.wav`；想一次听完可以直接听 `effect_compare.wav`。

## 8. 接主工程的状态（2026-10-27）

已经完成：

1. **立体声 DAC 路径**：
   - 新增 `music_pt8211_tx_stereo.v`：左/右各一个 16-bit 样本，WS=0 发左字、WS=1 发右字；
   - 新增 `audio_gain_stereo.v`：左右共用主音量，各自乘 `master_volume/128`；
   - `top.v` 的信号链已改为：
     ```text
     poly_voice_square(mono) -> audio_vibrato -> L=R
       -> audio_effects_v2 -> audio_gain_stereo -> music_pt8211_tx_stereo
     ```
   - 效果器输入暂时把 `vibrato_sample` 同时接到 L/R；延迟、混响、合唱自己产生立体声差异；
   - 效果器滑杆尚未接 ADC，`fx_wet_position` 临时固定为 `7'd64`（约 50% 湿声）。
   - `music_pt8211_tx_stereo` 已用 Icarus 验证：连续两帧重建为 `L=0x1234, R=0xABCD`，WS 在第 1 位为 0、第 17 位为 1。
2. **模式按键**：`EX_KEY.1`（AB13，S2）经 `button_event` 5 ms 消抖后接类型键 `next_event`，内部下拉、按下为高（`PULL_MODE=DOWN` + `PRESSED_LEVEL=1`）。旁通键 `bypass_toggle` 还需要一个空闲 IO（建议脚踏，常开对地，内部上拉、`PRESSED_LEVEL=0`），硬件接好后才能上板；T18 仍是音色键。
3. **资源与整机时序**：已用 Gowin V1.9.12.04 对完整 `top` 跑通综合、布局布线、时序分析和 bitstream：
   - Logic 21,909/138,240（17,858 LUT + 4,051 ALU）
   - Register 14,816/139,095
   - BSRAM 99/340，DSP 92/298
   - `sys_clk` 50 MHz 下 Fmax = 50.043 MHz，setup/hold TNS 均为 0
   - 余量非常小（最差 setup slack 约 0.017 ns）；以后再加功能前要先重新跑时序。

还没做：

1. **三路滑杆的 ADC 前端**：`slider_adc.v` 里的 `ADCLRC` 一次转换只选一个模拟源。三个滑杆不能简单复制三份 `slider_adc`，需要：
   - 共用一套 ADC 前端 + 3 选 1 模拟 mux，或
   - 外部模拟 mux + 分时转换；
   数字侧的 `slider_driver` 逻辑可以复用。这个需要和硬件队友确认具体引脚/ bank。接好后把 `fx_wet_position/fx_wet_valid/fx_wet_strobe` 从固定值换成滑杆输出即可。
2. **上板验收**：立体声左右声道、效果模式切换、颤音/音色按键极性和效果器实际听感都还要在板子上确认；目前只到仿真 + 综合/布局布线。
3. **v1 效果器已删除**：原先根目录的 `audio_effects.v` / `audio_reverb.v` / `audio_chorus.v` / `audio_delay.v` / `effect_control.v` 没有任何模块实例化，属于死代码，已从仓库移除。需要 A/B 时从 git 历史取回。

> 注意：Gowin 布局布线时要打开 **Use SSPI as Regular IO** 和 **Use CPU as Regular IO**，
> 否则 U21/P19/R19 会报 “dedicated pin (CPU/SSPI)” 错误。

## 9. 参数调音入口

`audio_reverb_fdn.v` 顶部：

- `PREDELAY_SAMPLES`：默认 480（10 ms），想更贴脸可降到 240；
- `DAMPING_Q8`：默认 96，越大越亮、尾巴越短；
- `WET_MAKEUP_Q8`：默认 1024（4×），觉得湿声太冲可降到 768；
- `FB0..FB7`：反馈系数，越大 RT60 越长；
- `MOD_DEPTH`：默认 ±15 采样，想更“合唱”可加大；
- `STEREO_WIDTH_Q8`：默认 128（1.0），128 以上更宽但中间声会变薄。

`audio_delay_v2.v`：

- `DELAY_SAMPLES`：默认 14400（300 ms）；
- `FEEDBACK_Q8`：默认 140（0.547），越大重复次数越多；
- `DAMPING_Q8`：默认 160，越大高频保留越多；
- `IN_GAIN_Q8`：默认 200（0.781），控制第一次回声电平。

`audio_chorus_v2.v`：

- `BASE0_SAMPLES` / `BASE1_SAMPLES`：两个声部的基延迟；
- `DEPTH0_SAMPLES` / `DEPTH1_SAMPLES`：调制深度；
- `LFO_INC`：默认 220，对应 0.629 Hz；
- `WET_MAKEUP_Q8`：默认 256（1.0），一般不需要改。

改完参数后重新跑 `run.ps1 -Preview` 和 `analyze.py` 即可。
