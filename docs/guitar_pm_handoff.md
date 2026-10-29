# 吉他拨弦物理建模（音色 7）交接说明

- 更新：2026-10-30
- 状态：**模块和仿真全绿，未接 top**。接线由负责 `top.v` 的队友按本文第 4 节打补丁。
- 新增文件：
  - `fpga_music/src/physical/ks_string.v`（一根弦）
  - `fpga_music/src/physical/guitar_engine.v`（8 弦 + 查表 + 混音）
  - `fpga_music/src/physical/note_to_delay.v`（**自动生成**，128 项 note→延迟长度表）
  - `tools/ks_guitar.py`（定点黄金模型 + 生成表格/WAV/黄金样本）
  - `fpga_music/sim/tb_ks_string.v`、`tb_guitar_engine.v`、`tb_timbre_control.v`
- 改动文件：`fpga_music/src/controls/timbre_control.v`（新增 `ENABLE_GUITAR` 参数，默认 0）
- 注意：上游 `7d7b43d` 已删除 `src/sources.f`，编译列表见 4.4 节——要手工加文件。

## 1. 它是什么

**不是**第 8 种加法合成音色，是一套**并行的发声引擎**。音色键照旧按，只是选到 7 时，
送进 `audio_vibrato` 的样本从加法合成引擎换成这 8 根"弦"的输出：

```
                        ┌─ poly_voice_square ──> mixed_sample ─┐
分配器 voice_gate/… ────┤                                      ├─> mux ──> audio_vibrato ──> …
                        └─ guitar_engine(8 弦) ──> guitar_sample┘        (timbre_sel==7)
```

触摸键、力度、音序器、颤音、音量全部照旧，因为它们都在总线上，换的只是"发声单元"。

## 2. 原理（为什么没有弦也能"像弦"）

Karplus-Strong，核心就一句：**一条延迟线 = 一根弦**。

| 物理 | 实现 |
|---|---|
| 弦长决定音高 | 延迟线长度 N = fs/f − 0.5，分数部分线性插值（Q10） |
| 波的传播 | 每个样本把 `mem[ptr]` 读出来、处理、写到 `mem[ptr]`，指针每样本前进一格（环形） |
| 弦的弯曲损耗（高音先死） | 环路一阶低通 `lp = (x + x_prev) >>> 1` |
| 延音长短 | 每圈乘一个略小于 1 的增益（`ATTEN_DECAY`） |
| 拨弦那一瞬间 | 起音时用**滤波噪声**把延迟线灌满一次，之后**再也不注入任何信号** |
| 松键 | 换成更小的增益（`ATTEN_RELEASE`），余音自然散掉，不是突然切断 |

和加法合成的区别：加法合成每个样本都在算正弦/方波、包络是外部 ADSR 乘上去的；
物理建模起音之后环路里只有它自己，谐波结构是延迟线+低通**自然长出来**的，
所以拨得重一点、弦短一点，泛音和衰减会自己跟着变。

### 两个容易踩的点（改代码前必读）

1. **衰减是"每圈一次"，不是"每样本一次"。** 延迟线是**原地**写的，每个槽位每绕一圈
   才被乘一次。所以 `ATTEN_DECAY = 656` 对应每圈 `1 − 656/32768 ≈ 0.98`，不是每样本。
   早期按每样本推 `round(662/N)`，实测延音慢了三倍。
2. **第二抽头是"下一个写位置"，不是 `mem[ptr+1]` 的裸地址。** 指针走到末尾时要接回
   `mem[0]`（刚写进去的新值），读 `mem[N]` 是无效格。另外读口有 1 拍延迟，所以
   S_RD0 只发地址、S_RD1 收 `mem[ptr]`、S_WR 直接用 `rdata` 当第二抽头。

## 3. 接口

### `ks_string`

| 端口 | 说明 |
|---|---|
| `note_on` | 单拍脉冲：拨弦（可打断当前音） |
| `note_off` | 单拍脉冲：松键，进入快速衰减 |
| `delay_int[9:0]` / `delay_frac[9:0]` | 来自 `note_to_delay`，`note_on` 那一拍锁存 |
| `velocity[6:0]` | 1..127，`note_on` 那一拍锁存 |
| `sample_out[15:0]` / `sample_valid` | 每 `sample_ce` 出一个样本 |
| `active` | 仍在发声（含余音），余音散尽后自动落下 |

### `guitar_engine`（`STRINGS=8`）

端口与 `poly_voice_square` 对齐：`voice_gate / voice_trigger / voice_notes / voice_velocities` 只接**低 8 位/8 组**，
输出 `sample_out / sample_valid`，另有一路 `string_active` 可留给可视化（没接也不影响）。

- 声部 i 永远对应第 i 根弦。
- 音高表只有一份，起音时**串行**查：每个起音占 2 拍，8 个同时按下也只占 16 拍，
  而一个音频样本有 1041 拍，来得及。
- 混音：`sample_ce` 之后 8 拍为窗口，各弦各出 1 个样本，加法器累加，第 8 拍饱和输出
  （`MIX_SHIFT=1` 留 6 dB 余量）。

## 4. `top.v` 补丁（**由负责 top 的人接**）

### 4.1 新增实例（放在 `u_engine` 之后、`u_vibrato` 之前）

```verilog
    // ---- 音色 7：拨弦物理建模（8 弦并行引擎） ----
    wire signed [15:0] guitar_sample;
    wire               guitar_valid;

    guitar_engine #(.STRINGS(8), .MIX_SHIFT(1)) u_guitar (
        .clk(sys_clk), .rst_n(audio_rst_n), .sample_ce(sample_ce),
        .voice_gate(voice_gate[7:0]),
        .voice_trigger(voice_trigger[7:0]),
        .voice_notes(voice_notes[55:0]),
        .voice_velocities(voice_velocities[55:0]),
        .sample_out(guitar_sample),
        .sample_valid(guitar_valid),
        .string_active()
    );
```

### 4.2 mux：`u_vibrato` 的 `sample_in` / `sample_in_valid`

2026-10-30 版 `top.v` 里在 371–372 行，当前是：

```verilog
        .sample_in(mixed_sample),
        .sample_in_valid(mixed_valid),
```

改成：

```verilog
        .sample_in(timbre_sel == 3'd7 ? guitar_sample : mixed_sample),
        .sample_in_valid(timbre_sel == 3'd7 ? guitar_valid : mixed_valid),
```

### 4.3 打开音色键的 7 档：`u_timbre_control`（当前 298 行）

```verilog
    timbre_control #(.DEFAULT_TIMBRE(3'd0)) u_timbre_control (
```

改成：

```verilog
    timbre_control #(.DEFAULT_TIMBRE(3'd0), .ENABLE_GUITAR(1)) u_timbre_control (
```

> **4.2 和 4.3 必须一起改。** 只改 4.3 不改 mux，选中 7 会静音；只改 4.2 不改 4.3，
> 音色键根本到不了 7（`ENABLE_GUITAR=0` 时 0→1→2→3→4→5→0，和现在完全一样）。

### 4.4 编译列表

> **注意（2026-10-30）**：上游提交 `7d7b43d` 把 `fpga_music/src/sources.f` 删掉了，
> `synth/run_syn.tcl` 也停在旧文件表上（还列着已删除的 `ambient/*`，没有 `adc/`、`slider/`、
> `fx/`、`hdmi/` 的新文件）。所以接线要**手工往综合工程里加文件**，按下面三个顺序：

```
physical/note_to_delay.v
physical/ks_string.v
physical/guitar_engine.v
```

GUI 里加进同一个文件组即可；用 `run_syn.tcl` 的话在 `add_file` 段补三行（路径同其它
`fpga_music/src/...` 条目）。这三个文件不依赖被删掉的那几个模块。

## 5. 资源与时序（估算，以综合报告为准）

| 项 | 估计 |
|---|---|
| BSRAM | 8 块（每弦 1024×16，一读一写，综合成简单双口） |
| 乘法器 / DSP | 每弦 3 个：插值 18×10、激励 16×8、衰减 16×16 → 约 24 个 |
| LUT/FF | 每弦约 300–400 LUT、约 150 FF → 8 弦约 3 k LUT |
| 每样本时钟数 | 每弦 4 拍（8 弦并行）+ 混音窗口 8 拍 ≪ 1041 拍 |

GW5AST-138 上这些都在零头以内；即便综合器不把 16×16 收成 DSP，走 LUT 乘法也够。
`note_to_delay` 是 128 路组合 case，综合器会摊成 LUT，深度浅（两个 10 位输出），不影响时序。

## 6. 调参旋钮（全在 `ks_string.v` 的 parameter 里）

| 参数 | 默认 | 调它会发生什么 |
|---|---|---|
| `ATTEN_DECAY` | `16'd656` | 每圈增益 `1 − x/32768`，**变大 = 衰减变快、延音变短** |
| `ATTEN_RELEASE` | `16'd5572` | 松键后的每圈增益，决定"松手多快没声" |
| `EXC_LP_SHIFT` | `1` | 激励噪声的一阶低通：0 更亮更"电"，2 更闷更柔 |
| `EXC_GAIN_Q8` | `142` | 力度 127 时的激励幅度（Q8），整体响度 |
| `QUIET_LIMIT` / `QUIET_LEVEL` | `4096` / `8` | 连续这么多样本低于 −72 dBFS 就收弦（避免无限算下去） |
| `MIX_SHIFT`（engine） | `1` | 混音后右移量：0 更响但更容易削顶 |
| `DEPTH` | `1024` | 支持的最低音。MIDI 31（≈49 Hz）需要 N=980，够用；再低要加深度 |

注意 `ATTEN_DECAY` 是**每圈**的，改完要在 `tools/ks_guitar.py` 里同步改同名常量，
否则 `tb_ks_string` 的逐样本比对会失败（这正是它的作用）。

## 7. 怎么验

在 `fpga_music/sim` 下：

```bash
# 1) 重新生成音高表和黄金样本（改了参数/才需要）
py ../../tools/ks_guitar.py --gen-table
py ../../tools/ks_guitar.py --golden

# 2) 单弦：和 Python 定点模型逐样本比对 + 衰减/松键行为
iverilog -g2005 -s tb_ks_string -o tb_ks.vvp tb_ks_string.v ../src/physical/ks_string.v
vvp tb_ks.vvp

# 3) 8 弦引擎：和弦查表、混音、松键收弦
iverilog -g2005 -s tb_guitar_engine -o tb_ge.vvp tb_guitar_engine.v \
  ../src/physical/guitar_engine.v ../src/physical/ks_string.v \
  ../src/physical/note_to_delay.v
vvp tb_ge.vvp

# 4) 音色键循环（ENABLE_GUITAR=0/1 各一个实例）
iverilog -g2005 -s tb_timbre_control -o tb_tc.vvp tb_timbre_control.v ../src/controls/timbre_control.v
vvp tb_tc.vvp

# 5) 只想听：直接渲染 demo（不经过 RTL）
py ../../tools/ks_guitar.py        # 生成 sim/guitar_demo.wav
```

当前结果：

- `tb_ks_string`：**6000 个样本逐位一致**；起音峰值 13657，第 5000–5999 样本峰值 6060；
  松键后约 1.07 万个样本（0.22 s）收弦。
- `tb_guitar_engine`：C4/E4/G4 三根弦拿到正确的 N/frac（183/32、146/902、122/51），
  1012 个有效样本、峰值 20925；松键后约 1.14 万个样本全部收弦。
- `tb_timbre_control`：`ENABLE_GUITAR=0` 走 0→1→2→3→4→5→0，`=1` 走 0→…→5→7→0。

## 8. 限制与已知问题

1. **只有 8 根弦，对应声部 0–7。** 分配器是轮转分配，同时按 9 个键以上时，落到 8–31
   号声部的音在拨弦模式下**不会响**（加法合成模式不受影响）。要么接受这个限制（比赛
   评分只看 4 复音），要么在拨弦模式下把 `VOICE_COUNT` 降到 8。
2. **不用 ADSR。** 弦有自己的一套物理衰减，`adsr_envelope` 那套不参与；好处是松键后
   有余音，坏处是"松键立刻静音"的操作手感变了。
3. **`DEFAULT_TIMBRE` 不能设成 7。** 复位后 `timbre_sel=7` 时 mux 会立刻选到拨弦引擎，
   但此时没有任何键按下，是静音的——功能上没问题，只是容易让人以为坏了。
   模块里已有的 `$fatal` 检查只覆盖 0..5，别去改它。
4. **切走音色时余音不会"被切掉"**：弦仍在后台衰减，只是输出不选它。所以 7→0 再 0→7，
   上一次的余音可能已经没了，这是预期行为。
5. `note_to_delay.v` **不要手改**，它是 `tools/ks_guitar.py --gen-table` 的产物；
   要改音准就改 Python（`delay_for`）再重新生成。
6. 尚未上板验证；仿真用的是 `-g2005` + Icarus，Gowin 综合里唯一要注意的是
   `mem` 被声明成 `reg signed [15:0] mem [0:DEPTH-1]`、单读单写，符合 BSRAM 推断写法，
   若综合器报成 distributed RAM，检查是不是被加了口复位或异步读。
