# LCD 状态屏（ST7789 240×320）— 交接与接线说明

对应赛题：选题二 **核心 5「可视化」** 的一块补充（HDMI 之外的第二块屏），
同时给 **拓展 4** 的脱机演奏做状态提示。
2026-10-30 完成 RTL + 仿真（整帧 76800 像素逐点核对 + 出图检查），
**尚未接进 `top.v`**，接线与改动清单见第 3、4 节。

> **目录位置**：队友把 `src/` 留给「确定好的代码」，所以 LCD 这 5 个文件暂时放在
> **`fpga_music/wip/lcd/`**，没有进 `src/`。引脚约束也一起挪到了
> `fpga_music/wip/touch_audio.cst`。等定稿后整体搬进 `src/lcd/`、`src/touch_audio.cst`
> 即可，文中的路径都按 `wip/` 写。

## 1. 做了什么

一句话：用 **6 根普通 GPIO** 驱动一块 2.0 寸 ST7789 屏（4 线 SPI），
实时显示「当前在弹什么音、按下哪几个键、音量/音色/效果器到哪一档」。

```
top.v ──note_id/pad_mask/volume/timbre/fx──> lcd_status ──SPI──> J13 ──> ST7789
                                                  │
                                            st7789_driver（初始化 + 窗口 + 像素）
                                                  │
                                         lcd_spi_tx（一个字节 16 个 SCLK 沿）
```

**没有用显存**。240×320×16 bit = 1.2 Mbit，对这块板子来说不值当。
做法是：驱动要第 (x,y) 个像素时，`lcd_status` 当场用「坐标 + 一份锁存的参数快照」
算出颜色。代价是整屏画一次约 **0.39 秒**（SPI 6.25 MHz），做状态显示够用。

**屏幕初始化命令表**是从队友 `lcd_init.c` 逐条抄的，不是通用 ST7789 初始化码。
换屏（或者换批次）要重新对表，这一点写在 `st7789_init_rom.v` 的注释里了。

| 文件 | 作用 | 验证 |
| --- | --- | --- |
| `wip/lcd/lcd_spi_tx.v` | 4 线 SPI 字节发送器，模式 0，高位先出，按字节给 CS | 见整帧仿真 |
| `wip/lcd/st7789_init_rom.v` | 58 条初始化命令表（9 位：DC + 字节） | 上板看是否点亮 |
| `wip/lcd/st7789_driver.v` | 复位时序 / 初始化 / 窗口命令 / 逐点送色 | 上板 |
| `wip/lcd/lcd_font8x8.v` | 8×8 点阵，只含 A~G、#、0~9、-、空格 | 出图检查 |
| `wip/lcd/lcd_status.v` | 画面布局 + 刷屏状态机（对外只暴露 6 根引脚） | `sim/tb_lcd_status.v` PASS |
| `sim/tb_lcd_status.v` | SPI 抓包还原整帧，检查像素数并输出 `lcd_frame.ppm` | 76800/76800 像素全对 |

前三个是队友 `LCD屏幕/` 分支里的代码，逻辑没改，只补了中文注释；
后两个是新写的。

## 2. 画面长什么样

```
┌────────────────────────┐  y=0
│                        │
│        C  #            │  大号音符名 64×64（y 40..103）
│          4             │  八度 32×32（y 120..151）
│                        │
│  ▮▮ ▯▮ ▯▮ ▯▯ ▯▯ ▮▯ ... │  12 个触摸键，按下变绿（y 200..247）
│  ███████░░░░░░░        │  音量条 蓝（y 256..263）
│  ██████████░░░░        │  音色条 黄（y 266..273）
│  ████████████░░        │  效果器条 品红（y 276..283）
│  ████████████████████  │  状态条：绿=就绪 蓝=初始化 红=故障（y 288..319）
└────────────────────────┘  y=320
```

仿真出的实际画面见 `sim/lcd_frame.png`（由 `lcd_frame.ppm` 转的）。

刷新方式：初始化完成后死循环——请求整屏 → 逐点送 → 完成 → 空 10 µs → 再来一遍。
参数在「请求被接受」那一拍整体锁存，所以一屏里不会新旧参数混着显示。

## 3. 接线（按队友 `FPGA(1).md`，J13）

| 屏幕脚 | J13 针号 | FPGA 球位 | `top.v` 端口名 |
| --- | --- | --- | --- |
| SCL（时钟） | 3 | **C15** | `lcd_sclk` |
| SDA（数据） | 4 | **C14** | `lcd_mosi` |
| CS（片选） | 5 | **B13** | `lcd_cs_n` |
| DC（命令/数据） | 6 | **C13** | `lcd_dc` |
| RES（复位） | 7 | **A14** | `lcd_rst_n` |
| BLK（背光） | 8 | **A13** | `lcd_bl` |
| VCC | — | 3.3V | — |
| GND | — | GND | — |

> 队友文档末行把背光写成 `lcd_b`，是漏了个 `l`，按 `lcd_bl` 用。

**这对滑杆引脚的影响**：LCD 占了 J13 第 3、4 脚（C15/C14），
原来在那儿的两对滑杆已经挪到第 9/10 脚（B15/B16）和第 13/14 脚（A15/A16）。
`touch_audio.cst` 已经改好了，见第 5 节。

## 4. `top.v` 要改的地方

`top.v` 是队友的，下面只列改动，不动她的文件。

### 4.1 加 6 个输出端口

```verilog
    output wire lcd_sclk,
    output wire lcd_mosi,
    output wire lcd_cs_n,
    output wire lcd_dc,
    output wire lcd_rst_n,
    output wire lcd_bl,
```

### 4.2 例化 `lcd_status`

```verilog
    // ---- LCD 状态屏 ----
    // 当前在弹的音：取最近一次触发的声部
    reg [6:0] lcd_note;
    integer   lcd_vi;
    always @(posedge sys_clk or negedge audio_rst_n) begin
        if (!audio_rst_n) lcd_note <= 7'd60;          // 复位时显示 C4
        else begin
            for (lcd_vi = 0; lcd_vi < VOICE_COUNT; lcd_vi = lcd_vi + 1)
                if (voice_trigger[lcd_vi])
                    lcd_note <= voice_notes[lcd_vi*7 +: 7];
        end
    end

    lcd_status #(.CLK_HZ(CLK_HZ), .SPI_HALF_CYCLES(4)) u_lcd (
        .clk(sys_clk), .rst_n(rst_n),
        .note_id(lcd_note), .pad_mask(key_gate),
        .volume(master_volume), .timbre(timbre_sel), .fx_mode(effect_mode),
        .ready(sensor_ready), .error(sensor_error),
        .lcd_sclk(lcd_sclk), .lcd_mosi(lcd_mosi), .lcd_cs_n(lcd_cs_n),
        .lcd_dc(lcd_dc), .lcd_rst_n(lcd_rst_n), .lcd_bl(lcd_bl),
        .init_done(), .frame_done()
    );
```

信号都对得上现有的：`key_gate`（12 位）、`master_volume`（7 位）、
`timbre_sel`（3 位）、`effect_mode`（2 位）、`sensor_ready`、`sensor_error`。

> `rst_n` 用 `audio_rst_n` 还是 `rst_n`？推荐 `rst_n`——传感器故障时屏幕还能
> 亮着显示红色故障条，这正是它的用处。

### 4.3 按键映射：已按队友接线表定稿

队友 `FPGA(1).md` 里 7 个按键的功能排布和我们原来的 `cst` 完全不一样
（T18 她写八度＋、我们接音色……7 个球全部错位）。2026-10-30 三方确认后的结论：

- **和弦模式不做**，Y22 这个球空出来不用。
- **引导模式那个键实际当效果器旁通用**。
- 超声波（AA19/AB20）和蓝牙（AB21/AB22）是**计划要做的功能**，球位先占着，
  我们 `cst` 里暂时没有对应端口，等做到那一步再加。

最终映射（已经改进 `touch_audio.cst`）：

| 端口名（`top.v` 不用动） | 球位 | PMOD 脚 | 面板功能 |
| --- | --- | --- | --- |
| `button_octave_up_s` | T18 | PMOD0-6 | 按钮1 八度＋ |
| `button_octave_down_s` | U21 | PMOD0-10 | 按钮2 八度－ |
| `button_timbre_s` | Y21 | PMOD1-11 | 按钮3 音色切换 |
| ~~（和弦模式）~~ | ~~Y22~~ | PMOD1-12 | **废止，球位空着** |
| `button_fx_s` | **AA20** | PMOD1-7 | 按钮5 效果器选择（**新增的球**） |
| `button_fx_bypass_s` | AA21 | PMOD1-8 | 按钮6 效果器旁通 |
| `button_vibrato_s` | T21 | PMOD0-9 | 按钮7 颤音 |

> ✅ **T21 已确认**（2026-10-30 队友答复）：T21 这颗球之前是空的，
> 现在打算接**第 7 颗独立按键**做颤音。所以 `button_vibrato_s → T21` 是对的。
>
> ⚠️ 她的文档里编码器小节还留着一行「SW-PMOD0 T21」，那是**过期信息**：
> T21 已经给第 7 颗按键了，编码器的按压开关不能再接这个球。
> 如果那颗开关也要用，**Y22 正好空着**（和弦模式废止腾出来的），改一行即可。
>
> `button_vibrato_s` 在 `top.v` 里接的是 `held`（按住才有效、松手停止），
> 不是点一下切换，所以这颗键的用法是"按住颤音"。

**按键极性**：全部按「按下＝高电平、芯片内部下拉」写（`PULL_MODE=DOWN` +
`PRESSED_LEVEL=1'b1`）。如果实际接成按下接地，所有按键都是反的。

## 5. `touch_audio.cst` 要加的行

LCD 那 6 根（等 `top.v` 加了端口再加，否则综合会报找不到端口）：

```tcl
// ---- LCD ST7789 状态屏（J13 第 3~8 脚）----
IO_LOC "lcd_sclk"  C15;
IO_PORT "lcd_sclk"  IO_TYPE=LVCMOS33 PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;
IO_LOC "lcd_mosi"  C14;
IO_PORT "lcd_mosi"  IO_TYPE=LVCMOS33 PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;
IO_LOC "lcd_cs_n"  B13;
IO_PORT "lcd_cs_n"  IO_TYPE=LVCMOS33 PULL_MODE=UP DRIVE=4 BANK_VCCIO=3.3;
IO_LOC "lcd_dc"    C13;
IO_PORT "lcd_dc"    IO_TYPE=LVCMOS33 PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;
IO_LOC "lcd_rst_n" A14;
IO_PORT "lcd_rst_n" IO_TYPE=LVCMOS33 PULL_MODE=UP DRIVE=4 BANK_VCCIO=3.3;
IO_LOC "lcd_bl"    A13;
IO_PORT "lcd_bl"    IO_TYPE=LVCMOS33 PULL_MODE=DOWN DRIVE=4 BANK_VCCIO=3.3;
```

**已经改好的部分**（`touch_audio.cst`，跟着队友的接线表走的）：
为了给 LCD 让出 J13 第 3~6 脚，四对 ADC 差分对挪了位置——

| 通道 | 原来 | 现在 | 对应 |
| --- | --- | --- | --- |
| 压力4 | B15/B16 | **F13/F14** | FSR1（J13 第 30/29 脚） |
| 压力5 | A15/A16 | **C18/C19** | FSR12（J13 第 40/39 脚） |
| 滑杆1 弯音 | C14/C15 | **B15/B16** | J13 第 10/9 脚 |
| 滑杆2 湿度 | C13/B13 | **A15/A16** | J13 第 14/13 脚 |

> 🔴 **待上板确认**：F13/F14 和 C18/C19 能不能当 `TLVDS_IBUF_ADC` 用，
> 队友自己的表里 FSR1 那行就打了个「？」。综合和布局布线能过不代表
> ADC 引脚对，先看 Gowin 的引脚报告，再上板测波形。

**Gowin 已经验证过了**（2026-10-30 全流程综合，P&R + bitstream 都过）：
F13/F14 → `sensor_adc_p/n[4]`、C18/C19 → `sensor_adc_p/n[5]`、
B15/B16 → `[13]`、A15/A16 → `[14]`，全部落在 Bank 2 差分对上，
满足 `adc15_bank2.v` 开头「每对 p/n 必须是 Bank2 差分对」的要求。
原来空出来的 C15/C14、B13/C13、A14/A13 正好给 LCD。
时序 TNS=0，50 MHz 满足。

**同一个 `cst` 里还改了按键映射**（改成第 4.3 节的最终版）：6 个按键球位重新分配，
新占 PMOD1 第 7 脚 AA20 做效果器选择，Y22 因和弦模式废止而空出。

## 6. 自测

```bash
cd fpga_music/fpga_music/sim

# 整帧仿真：抓 SPI 还原像素，检查数量，输出 lcd_frame.ppm
iverilog -g2005 -o tb_lcd.vvp tb_lcd_status.v \
  ../wip/lcd/lcd_font8x8.v ../wip/lcd/lcd_spi_tx.v \
  ../wip/lcd/st7789_init_rom.v ../wip/lcd/st7789_driver.v \
  ../wip/lcd/lcd_status.v && vvp tb_lcd.vvp

# 看画面（需要 Pillow）
py -c "from PIL import Image; Image.open('lcd_frame.ppm').resize((480,640),Image.NEAREST).save('lcd_frame.png')"
```

仿真里 `CLK_HZ=1000`、`SPI_HALF_CYCLES=1`，把毫秒延时压到 1 拍，
不然整帧仿真要跑好久。**这不影响上板**——上板用默认的 50 MHz / 4 拍。

综合：

```bash
cd fpga_music
sh synth/gen_run_syn.sh      # 从 src/sources.f 重新生成 run_syn.tcl
C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe synth/run_syn.tcl
```

注意：上游 `7d7b43d` 已经把 `src/sources.f` 删了，现在 `run_syn.tcl` 的 `add_file`
是手写维护的，暂时没有 lcd 那 5 行（文件还在 `wip/lcd/`，没进 `src/`）。
`wip/sources.f` 里已经写好了这 5 行，等 LCD 定稿搬进 `src/lcd/` 之后，
把 `wip/sources.f` 的内容并回 `src/sources.f`，再跑 `gen_run_syn.sh` 就有了。

## 7. 已知限制

1. **整屏刷新 0.39 秒**。音符变化到屏幕更新最多差一屏。要做快就得分区域刷新
   （驱动本身就支持任意窗口，`lcd_status` 里加脏区标记即可），现在没做。
2. **初始化命令表不通用**。换屏、换批次要重新对。
3. **没有做旋转/横屏**。`MADCTL=0x00` 是竖屏正向，要横屏改参数再加坐标变换。
4. **背光直接由 `init_done` 控制**，初始化完成才亮，避免上电花屏。
5. **屏幕刷新占了 SPI 带宽**，但 SPI 是独立的 6 根线，不占音频、不占 HDMI。
