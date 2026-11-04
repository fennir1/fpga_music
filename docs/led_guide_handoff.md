# 脱机演奏 LED 曲目指引 — 交接与接线说明

对应赛题：选题二 **拓展 4「智能联动与脱机拓展功能」**（脱机演奏 LED 曲目指引），
同时给 **拓展 3** 的「LED 演奏指引」提供素材。2026-10-30 完成 RTL + 模块级/端到端 TB，
**尚未接进 `top.v`**，接线方法见第 3 节。

> **目录位置**：队友把 `src/` 留给「确定好的代码」，所以音序器和 LCD 这一套
> （`sequencer_core.v`、`song_rom.v`、`note_map.v`、`lcd/`）暂时放在
> **`fpga_music/wip/`**，没有进 `src/`。`note_merge.v`、`song_control.v`、
> `led_guide.v`、`ws2812_chain.v` 是之前就提过、已经定下来的，仍在 `src/` 原位。
> 下面所有路径都按这个来写；等这一套定稿，整体搬进 `src/sequencer/` 和 `src/lcd/`，
> 再把 `tools/song2rom.py` 的 `out_path` 改回 `src` 就行。

## 1. 做了什么

一句话：把歌谱编译成「音符事件表」存进片上 BSRAM，运行时按拍读出、**照样送进现有
合成引擎逐样本生成**，同时点亮 12 颗 WS2812 提示该按哪个键。

```
songs/*.song ──tools/song2rom.py──> wip/sequencer/song_rom.v (36 位事件字)
                                          │
 button ──song_control──> song_sel/auto_play/restart ──sequencer_core──> seq_gate/seq_on/seq_notes
                                          │                                   │
 touch_note_mapper ──> octave_control ────┴── note_merge ────> music_voice_allocator（原样）
                                                                     │
                                              led_guide ──> ws2812_chain ──> J16（板载 + 外接灯条）
```

**合规性**：ROM 里存的是 `start_tick / 时长 / MIDI 音高 / 力度`，不是 PCM。
发声仍是 `poly_voice_square` + `instrument_voice_shared` 逐样本合成，和手弹走同一条
通路，评委看 RTL 和频谱都能对上。

| 文件 | 作用 | 验证 |
| --- | --- | --- |
| `tools/song2rom.py` | `.song` 文本 → `song_rom.v`（4 首 × 256 事件） | 生成结果逐字核对 |
| `tools/song_preview.py` | 四首渲染后串成一条试听 WAV | 与 `song2wav.py` 同一套渲染 |
| `wip/sequencer/song_rom.v` | 自动生成，**勿手改** | 同上 |
| `wip/sequencer/sequencer_core.v` | 走带、预取、起音/收音、曲终、循环 | `sim/tb_sequencer_core.v` PASS |
| `wip/sequencer/note_map.v` | 绝对音高 → 槽位（音名 % 12）+ 八度档位 | `sim/tb_note_map.v` PASS（0..127 穷举） |
| `src/sequencer/note_merge.v` | 触摸 + 音序器合流，触摸优先 | `sim/tb_note_merge.v` PASS |
| `src/sequencer/song_control.v` | 单键：短按换曲、长按播放/暂停 | `sim/tb_song_control.v` PASS |
| `src/led/led_guide.v` | 12 键灯 + 预告 + 拍灯 | `sim/tb_led_guide.v` PASS |
| `src/led/ws2812_chain.v` | N 像素 WS2812 驱动（50 MHz） | `sim/tb_ws2812_chain.v` PASS |
| `sim/tb_sequencer_chain.v` | 音序器→合流→allocator 接口 + 灯 端到端（小星星） | PASS（42 事件全对） |
| `sim/tb_fur_elise_chain.v` | 第 4 首致爱丽丝的键号/音高/灯（66 事件） | PASS（66 事件全对） |
| `sim/tb_note_map.v` | MIDI 0..127 穷举，槽位/八度逐点比对 | PASS（128/128） |
| `sim/tb_sequencer_wide.v` + `sim/song_rom_wide.v` | 跨八度走带（C4/E5/A3/B4/C5/A4） | PASS（槽位/八度全对） |

自测命令（在 `fpga_music/fpga_music/sim` 下）：

```bash
iverilog -g2005 -s tb_sequencer_chain -o tb_chain.vvp tb_sequencer_chain.v \
  ../wip/sequencer/sequencer_core.v ../wip/sequencer/song_rom.v \
  ../wip/sequencer/note_map.v \
  ../src/sequencer/note_merge.v ../src/led/led_guide.v && vvp tb_chain.vvp

# 音高映射（0..127 穷举）与跨八度走带
iverilog -g2005 -o tb_nm.vvp tb_note_map.v ../wip/sequencer/note_map.v && vvp tb_nm.vvp
iverilog -g2005 -o tb_w.vvp tb_sequencer_wide.v song_rom_wide.v \
  ../wip/sequencer/sequencer_core.v ../wip/sequencer/note_map.v && vvp tb_w.vvp
```

## 2. 行为约定

- **1 tick = 1/48 拍**；`song_info.frames_per_tick` 按 BPM 算好（120 BPM → 500 个采样，
  约 10.4 ms），音序器只做计数比较，不占乘法器。
- 曲首留 1 拍（48 tick）前奏给 LED 指引留反应时间；四首曲子都是这样生成的。
- 音高是绝对 MIDI（0..127），不限于 12 键音域。`note_map` 把它拆成两样东西：
  `slot = note % 12`（12 键接口的槽号，LED 按音名点灯）和
  `octave = floor(note/12) - 5`（相对 C4 的档位，另走 `next_octave*/cur_octave`
  给 LCD 提示人手换挡）。同一音名跨八度共用同一颗灯，这是刻意的：灯只表示音名。
  `song2rom.py` 对 `BASE_NOTE..BASE_NOTE+11` 之外的音只给提示，不再拒收。
- 触摸优先：手指按住某键时，同一键上的自动音被抑制（不重复起音）；手指松开而该键的
  自动音还在，就补一个 on 脉冲把音交还给音序器。
- `auto_play=0` 时音序器整路屏蔽，已发出的自动音在下一批里释放。
- 曲终 `song_end` 拉高；`loop_en=1` 则自动回到曲首。
- **八度键只影响手弹**：合流点在 `octave_control` 之后，自动音按谱面绝对音高走，
  不叠加全局移调；换八度提示由 LCD 负责，灯条不参与。

### 2.1 给 LCD 用的输出

`sequencer_core` 除了原来的 12 槽接口，还多出四组只读信号，专门喂小屏，
**不参与发声路径**，接不接都不影响声音：

| 信号 | 位宽 | 含义 |
| --- | --- | --- |
| `cur_note` / `cur_octave` | 7 / 5（有符号） | 正在响的绝对音高和八度档位 |
| `next_note0` / `next_octave0` | 7 / 5（有符号） | 下一个音的绝对音高和八度档位 |
| `next_note1` / `next_octave1` | 7 / 5（有符号） | 再下一个音（预告用，可只取 0 号） |

八度档位以 C4 为 0（C4=0、C5=+1、C3=-1），范围 -5..+5；`next_key0` 仍然是
`note % 12` 的槽号，和灯条一一对应。LCD 那边把 `cur_octave` 换成 “C4/C5/C3”
这种字符串显示即可，不需要再算音符名——`cur_note % 12` 就是音名下标。
无人演奏/曲终时 `cur_note` 保持最后一个音，`next_key*` 回到 `4'hF`。

## 3. 顶层接线（`fpga_music/src/top.v`）

### 3.1 新增一个按钮端口

```verilog
    input wire button_song_s,   // 曲目键：短按换曲、长按 1.5 s 播放/暂停
```

`touch_audio.cst` 相应加两行（**引脚待定**，任何空闲 PMOD/按键脚都行；与其它键同极性，
内部下拉、按下为高，按钮另一端接 3.3 V）：

```
IO_LOC "button_song_s" <PIN>;
IO_PORT "button_song_s" IO_TYPE=LVCMOS33 PULL_MODE=DOWN DRIVE=8;
```

若暂时没有多余按钮，可先不接，用 `song_control` 的 `AUTO_PLAY_AT_RESET=1'b1` 上电即播。

### 3.2 音序器 + 合流（放在 `octave_control` 之后、`u_allocator` 之前）

```verilog
    // ---- 脱机演奏 ----
    wire [3:0]  song_sel;
    wire        auto_play, seq_restart;
    wire [11:0] seq_gate, seq_on, seq_off;
    wire [83:0] seq_notes, seq_vels;
    wire [15:0] seq_tick_pos, seq_ticks_to_next;
    wire [5:0]  seq_beat_pos;
    wire [3:0]  seq_next_key0, seq_next_key1;
    wire        seq_note_active, seq_song_end;

    song_control #(
        .DEBOUNCE_CYCLES(250000),   // 5 ms
        .HOLD_CYCLES(75000000),     // 1.5 s @ 50 MHz
        .PRESSED_LEVEL(1'b1),
        .SONG_COUNT(4),
        .AUTO_PLAY_AT_RESET(1'b0)
    ) u_song_control (
        .clk(sys_clk), .rst_n(audio_rst_n), .button_in(button_song_s),
        .song_sel(song_sel), .auto_play(auto_play), .restart_pulse(seq_restart)
    );

    sequencer_core #(.BASE_NOTE(BASE_NOTE)) u_sequencer (
        .clk(sys_clk), .rst_n(audio_rst_n), .sample_ce(sample_ce),
        .song_sel(song_sel), .run(auto_play), .restart(seq_restart), .loop_en(1'b1),
        .seq_gate(seq_gate), .seq_on(seq_on), .seq_off(seq_off),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .tick_pos(seq_tick_pos), .beat_pos(seq_beat_pos),
        .ticks_to_next(seq_ticks_to_next),
        .next_key0(seq_next_key0), .next_key1(seq_next_key1),
        .note_active(seq_note_active), .song_end(seq_song_end)
    );

    wire [11:0] mix_gate, mix_on;
    wire [83:0] mix_notes, mix_velocities;
    wire        mix_event_valid;

    note_merge u_note_merge (
        .clk(sys_clk), .rst_n(audio_rst_n), .auto_play(auto_play),
        .key_gate(key_gate),
        .key_on(key_on & octave_note_valid),
        .key_notes(octave_key_notes),
        .key_velocities(key_velocities),
        .key_event_valid(key_event_valid),
        .seq_gate(seq_gate), .seq_on(seq_on),
        .seq_notes(seq_notes), .seq_vels(seq_vels),
        .mix_gate(mix_gate), .mix_on(mix_on),
        .mix_notes(mix_notes), .mix_velocities(mix_velocities),
        .mix_event_valid(mix_event_valid)
    );
```

`u_allocator` 的 5 根线改成：

```verilog
        .event_valid(mix_event_valid),      // 原 velocity_event_valid
        .key_gate(mix_gate),                // 原 velocity_key_gate & velocity_note_allowed
        .key_on(mix_on),                    // 原 velocity_key_on & velocity_note_allowed
        .key_notes(mix_notes),              // 原 velocity_key_notes
        .key_velocities(mix_velocities),    // 原 velocity_key_values
```

> **2026-10-30 补**：上游 `7d7b43d` 之后，手弹链路变成了
> `touch_note_mapper → octave_control → velocity_bank → u_allocator`（力度来自压力 ADC）。
> 所以合流点应放在 **`velocity_bank` 之后、`u_allocator` 之前**，上面 `note_merge` 的
> “key_*” 输入改成 `velocity_bank` 的输出：
>
> ```verilog
>         .key_gate(velocity_key_gate & velocity_note_allowed),
>         .key_on(velocity_key_on & velocity_note_allowed),
>         .key_notes(velocity_key_notes),
>         .key_velocities(velocity_key_values),
>         .key_event_valid(velocity_event_valid),
> ```
>
> 这样自动音直接用谱面里的力度，不必再等压力 ADC 采样；手弹音的力度采集不受影响。

注意：合流点在 `octave_control` **之后**，所以八度键只影响手弹，不影响自动演奏的音高；
LED 指引按键号走，也和八度无关。

### 3.3 LED：用 13 像素链替换 `status_rgb`

删掉：

```verilog
    status_rgb u_rgb (.clk(sys_clk), .rst_n(rst_n), .grb(rgb_color), .pin(rgb_out));
```

换成（`rgb_out` 仍是 J16 那根线，接法不变）：

```verilog
    wire [23:0] status_led_grb = sensor_error ? 24'h000800 :
        !sensor_ready ? 24'h000008 : 24'd0;   // 0 = 正常，板载灯改做拍灯

    wire [13*24-1:0] led_frame;
    led_guide #(.PIXELS(13)) u_led_guide (
        .clk(sys_clk), .rst_n(rst_n), .auto_play(auto_play),
        .status_grb(status_led_grb),
        .key_gate(key_gate),
        .seq_gate(seq_gate), .seq_vels(seq_vels),
        .next_key0(seq_next_key0), .next_key1(seq_next_key1),
        .ticks_to_next(seq_ticks_to_next), .beat_pos(seq_beat_pos),
        .frame(led_frame)
    );
    ws2812_chain #(.PIXELS(13)) u_ws2812 (
        .clk(sys_clk), .rst_n(rst_n), .frame(led_frame), .pin(rgb_out)
    );
```

> **2026-10-30 补**：上游 `7d7b43d` 已删除 `src/sources.f`，`synth/run_syn.tcl` 也停在旧
> 文件表上（仍列着已删的 `ambient/*`，没有 `adc/`、`slider/`、`fx/`、`hdmi/` 新文件）。
> 接线时手工往综合工程里加这 6 个文件：`sequencer/sequencer_core.v`、
> `sequencer/song_rom.v`、`sequencer/note_merge.v`、`sequencer/song_control.v`、
> `led/led_guide.v`、`led/ws2812_chain.v`。顶层不再需要 `status_rgb.v`（先留着不影响）。
>
> **2026-11-04 补**：灯带取色换成 `led/music_note_strip.v` + `led/music_argb_ws2812.v`
> （`led_guide.v`/`ws2812_chain.v` 不再进整机综合，文件先留着）。
> 12 颗灯珠实物是蛇形：像素 1..7 = 下排 C D E F G A B（左→右），
> 像素 8..12 = 上排 A# G# F# D# C#（右→左，灯带在右端折返）。键号是半音顺序，
> 所以 `PIX_MAP = 48'h67584932A1B0`；多余 3 颗已剪掉，`TRAIL_PIXELS=0`。

## 4. 灯条硬件 / 电流

- 链路：FPGA **J16** → Q16 电平转换 → R121 49.9 Ω → 板载 U15 (WS2812) DIN →
  U15 DOUT → J24 第 3 脚 → 外接灯条。**板载那颗是链上第 0 颗**，外接灯条第 1 颗起是键 0。
- 供电：U42 (MT9700) 5 V 负载开关，**限流 0.45 A**。13 颗全白要 780 mA，会拉爆，
  所以 `music_note_strip` 把单通道压在 `LEVEL=8`（约 3%）：12 颗同亮约 20 mA 量级，
  加板载仍在预算内。现场若想更亮，改 `LEVEL`，但别让 12 颗同时全亮。
- 没插外接灯条时，U15 的 DOUT 悬空，板载灯照常工作，功能不受影响。
- 灯条实物排布不是「从左到右 = 键 0..11」：像素 1..7 是下排 7 个白键（左→右），
  像素 8..12 是上排 5 个黑键（右→左）。`PIX_MAP = 48'h67584932A1B0` 把半音键号
  0..11 指到对应像素；改灯珠数量时同步改 `TRAIL_PIXELS`。

## 5. 改谱流程

```bash
# 1. 编辑 fpga_music/songs/*.song（每行：音名 拍数 [力度]，R 表示休止）
# 2. 重新生成 ROM（Python 3）
py tools/song2rom.py
# 3. 看生成文件头部的注释确认四首曲子的事件数/时长
# 4. 想核对"每个音落在第几号键"，加 --table
py tools/song2rom.py --table
# 5. 不开板子先听一遍（简易音色，只为核对音高/节奏/移调）
py tools/song2wav.py        # 写到 fpga_music/sim/song_<序号>_<文件>.wav
py tools/song2wav.py 3      # 只渲染第 3 首
py tools/song_preview.py    # 四首串成一条带子，写到 sim/all_songs_preview.wav（发人试听用）
```

文件头支持三个指令：`# name:`（曲名）、`# bpm:`（速度，只影响每 tick 的采样数）、
`# transpose: -5`（整首移调几个半音，**谱面按原调写**，越界检查在移调之后做）。
有了移调，原调音域超出一个八度的曲子也能写。

内置四首（全部公有领域，谱源写在各自的 `.song` 文件头）：

| 槽 | 文件 | 曲子 | 事件 | 时长 | BPM |
| --- | --- | --- | --- | --- | --- |
| 0 | `01_jasmine.song` | 茉莉花（江苏民歌） | 65 | 45.6 s | 75 |
| 1 | `02_twinkle.song` | 小星星 | 42 | 24.5 s | 120 |
| 2 | `03_canon.song` | 卡农（Pachelbel）高潮段 | 84 | 28.8 s | 30 |
| 3 | `04_fur_elise.song` | 致爱丽丝（主题 + 发展段） | 66 | 20.4 s | 75 |

- **卡农的 30 BPM 是刻意的**：原谱高潮段是十六分、三十二分音符连跑，bpm 60 时一个
  三十二分只有 125 ms，人跟着灯根本按不过来。降到 30（1 拍 2 s）后最短的音有 250 ms。
  **节奏一个音没动**，只把速度对半砍。
- **致爱丽丝**只走一遍 A 段（第 1–8 小节）→ 第 9–12 小节的模进（`xi do re mi / sol fa mi re
  / fa mi re do / mi re do xi`，冲到全曲最高音 E6）→ 第 13–15 小节主题再现收 A4。
  原谱 A 段本来是反复两遍的，这里按需求去掉了一遍。
- 两只老虎、欢乐颂、小玛丽 lamb 挪到 `songs/unused/`（脚本只扫 `songs/*.song`，不递归）。
要换曲子就整份替换 `.song` 文件；要加第 5 首需要把 `SONG_SLOTS` 改成 5 并重跑脚本
（ROM 深度跟着变，`sequencer_core` 的 `song_sel` 已经是 4 位，不用改；但
`song_control` 的 `SONG_COUNT` 参数要同步）。

## 6. 资源与时序预估

- `song_rom`：1024 × 36 bit → 2 块 BSRAM（340 块的 0.6%）。
- `sequencer_core`：约 400 个触发器 + 少量比较器，无乘法器。
- `led_guide` + `ws2812_chain`：约 400 个触发器（含 312 位移位寄存器），无 BSRAM/DSP。
- 时序影响：新逻辑都在 50 MHz 域，路径短（最长的是 16 位比较），**不进 `u_engine`
  那条已经 −1.349 ns 的关键路径**；但整机 PnR 后必须重看 setup slack。
- 延迟：音符事件到起音 = 1 个 tick 边界（≤10.4 ms 的音乐时间分辨率）+ 1 个采样，
  与「控制到发声 ≤10 ms」的指标不是同一个量（那是指手弹路径），答辩时说清楚。

## 7. 还缺的东西（需要队友/实物确认）

1. **曲目键的引脚**（`button_song_s`）——需要一个空闲按键脚 + cst 两行。
2. **12 颗灯条的实物顺序**：确认灯条第 1 颗到底对应哪个触摸键，不对就改 `PIX_MAP`。
3. **灯条是否已到货**：没有灯条时先只用板载灯也能演示（拍灯 + 状态）。
4. 曲目单是否就用这四首（茉莉花 / 小星星 / 卡农 / 致爱丽丝，全部公版，无版权问题）。
5. `top.v` 由谁改：三处改动（端口、音序器/合流、LED 替换），互相独立，可以先只接
   LED（第 3.3 节）验证灯带，再接音序器。
