# video_v — HDMI 显示沙盒（时序 / TMDS / 测试图）

这个目录是独立的 HDMI 输出沙盒，**没有修改 `top.v`、`main` 分支或任何 v1 文件**。套路和 `fx_v2/` 一样：先在 PC 上用 Icarus 把每一层跑通，再接进主工程。

当前状态：**第 1–6 步完成，仿真全绿（含整帧解码），带引脚约束的综合 + 布局布线通过（0 时序违例），尚未上板**。

- `rtl/video_timing.v` —— 参数化光栅时序发生器（x / y / de / hsync / vsync / frame_start / line_start）；
- `rtl/tmds_encoder.v` —— DVI 1.0 / HDMI 的 8b10b TMDS 编码器，单通道；
- `rtl/video_pattern.v` —— 8 条彩条，用于第一张上板图；
- `rtl/hdmi_serializer.v` —— 3 条数据 lane + 1 条时钟 lane，4×`OSER10` + 4×`ELVDS_OBUF`；
- `rtl/pll_hdmi.v` —— 直接例化 Gowin `PLL`，一路像素时钟 + 一路 5× 串行时钟；
- `rtl/hdmi_top.v` —— 把上面全部拼起来，50 MHz 进、4 对差分出；
- 七个对应 testbench 在 `sim/`，综合/布线脚本和引脚约束在 `synth/`。

## 1. 整条链路，按顺序

```text
        25 MHz 像素域                              125 MHz 串行域
  ┌──────────────────┐   (x,y,de)   ┌────────────┐  q[9:0]  ┌──────────┐
  │  video_timing    │─────────────►│  内容模块  │─────────►│  TMDS    │──► 3 对
  │  hc/vc → x/y/de  │              │ 彩条/频谱… │  (r,g,b) │  encoder │    D0..D2
  └──────────────────┘              └────────────┘          └──────────┘
          │                                                      │
          └── hsync / vsync ──► TMDS 编码器在 de=0 时发控制符号 ◄─┘
```

1. `video_timing` 把像素时钟数成 (x, y)，并给出 de（有效像素）和两种同步；
2. 内容模块只认 (x, y, de) → (r, g, b)，**不看别的**——所以换画面只是换一个模块；
3. 每个颜色通道各一个 `tmds_encoder`，de=1 编码像素，de=0 编码控制符号（hsync/vsync 就藏在这里）；
4. `hdmi_serializer` 把三个 10 bit 码字串成 3 对差分，第 4 对发 1× 像素时钟。

## 2. 硬件事实（Tang Mega 138K NEO Dock 31004）

| 信号 | P | N |
| --- | --- | --- |
| TMDS D2（红） | K17 | J17 |
| TMDS D1（绿） | J15 | H15 |
| TMDS D0（蓝） | J14 | H14 |
| TMDS CK | G15 | G16 |
| EDID SCL / SDA | M13 / L13 | |
| CEC | T14 | |

- 全部在 bank 3，Gowin 器件数据里这四对都是 `TRUELVDS` 配对（A/B 两半同属一个 IO site）；板上 Type-A 座子前有 49.9 Ω 串阻 + 100 nF 交流耦合 + RCLAMP ESD。
- bank 3 的 VCCO 是 3.3 V，所以输出用 **`ELVDS_OBUF` + `IO_TYPE=LVCMOS33D DRIVE=8`**（模拟 LVDS），不是 2.5 V 的真 LVDS25。选型理由和退回 LVDS25 的条件见 9.1。
- **HPD 已经用 R169(5.1K)/R168(10K) 上拉到 5 V，不需要 FPGA 引脚**；EDID 只在要读显示器能力时才需要，固定分辨率可以完全不读。
- 100 nF 交流耦合是"直流平衡必须做对"的原因：编码器的 running disparity 要是漂了，耦合电容会被充偏，接收端迟早丢锁。

## 3. 分辨率与时钟

50 MHz 参考时钟进 Gowin `PLL`（注意是 `PLL`，不是 `rPLL`），两路输出：像素时钟 + 5 倍串行时钟。

| 模式 | 像素时钟 | 串行时钟 | 需不需要精确 | VCO / ODIV（像素、串行） |
| --- | --- | --- | --- | --- |
| 640×480@60 | 25.000 MHz（标准 25.175） | 125.000 | 否，59.5 Hz 显示器照收 | 750 / 30、6 |
| 800×600@60 | 40.000 MHz（精确） | 200.000 | 是 | 800 / 20、4 |
| 720×480@60 | 27.000 MHz（精确） | 135.000 | 是 | 分数分频 FBDIV 13.5 |

**VCO 必须落在 650–1300 MHz**（Gowin 布局布线会按 `FCLKIN*FBDIV_SEL*(MDIV+FRAC/8)/IDIV` 检查并报 `PA1019`）。行为模型只做除法、不检查范围，所以仿真里 500 MHz 也能跑出 25/125 MHz——第一版就是这么写的，直到 PnR 才被打回。现在 50 MHz×15 = 750 MHz，`tb_pll_hdmi` 里也加了这条算术检查，改分频参数时仿真阶段就会响。

先用 640×480：时序参数最宽松，任何显示器都认。

| 模式 | H_ACTIVE/FRONT/SYNC/BACK | V_ACTIVE/FRONT/SYNC/BACK | 同步极性 |
| --- | --- | --- | --- |
| 640×480@60 | 640 / 16 / 96 / 48（共 800） | 480 / 10 / 2 / 33（共 525） | 负 |
| 800×600@60 | 800 / 40 / 128 / 88（共 1056） | 600 / 1 / 4 / 23（共 628） | 正 |

## 4. 内容模块契约

```verilog
(x, y, de) → (r, g, b)   同一拍，组合输出
```

`video_pattern.v` 就是模板：`de=0` 或出屏一律输出黑。内部要流水的模块（频谱、示波器）必须**自己**把 (x, y, de) 延迟同样的拍数，不能指望外面等它。

这条契约是刻意定的：以后彩条 / 实时频谱 / 波形 / 李萨如 / 分音柱状图全是同一个接口，`top` 里只换一行实例化。

## 5. TMDS 编码：两个坑

1. **第一级的判据是"跳变最少"，不是"1 最少"。** `d = 0x01` 用 XOR 编出来是 `q_m[7:0] = 0xFF`——八个 1，但零跳变，这是对的。测试里因此断言"跳变数 == min(ones(d[7:1]), 7−ones(d[7:1]))"，而不是断言 q_m 里 1 的个数。
2. **第二级的 `cnt` 必须是真实的累积 (ones − zeros)。** 它决定要不要取反，用近似值会让真实 disparity 慢慢漂。本项目第一版就是 `q_m[8]=0` 的两个分支写错了 ±2 的方向，仿真里一整个 0..255 走完剩 +22；改正后每一整轮都精确回到 0，峰值 ±8。这类 bug 编解码往返测试查不出来（q[9]/q[8] 自洽），只有测直流平衡才查得出来。

`q` 是寄存器输出，**比 (d, c, de) 晚一拍**。所以 top 里不要拿 timing 的 de 去和 q 对齐；凡是与 q 同拍的信号，都要多打一拍。

## 6. 串行化：四条 lane

`hdmi_serializer.v` 里每条 lane = `OSER10` + `ELVDS_OBUF`：

- `OSER10` 一个 `FCLK` 周期吐 2 bit（DDR），所以 **`FCLK` = 5×像素时钟**，10 bit 正好一个像素；
- **D0 最先出去**（DVI 要求 LSB first）。这一条不是查文档查来的，是拿 Gowin 的 `prim_sim.v` 模型验出来的：模型里 `d_reg0 <= {D9..D0}`，移位时先丢掉 `d_reg2[0]`、`d_reg2[1]`，所以顺序是 D0→D9；
- 时钟 lane 走第 4 个 `OSER10`，送常量 `10'b1111100000`。10 bit 里 5 个 1、5 个 0，串出来就是一个 50% 占空比的 1× 像素时钟，而且和三条数据 lane 用同一个原语、同一组时钟，skew 天然对齐；
- 也见过用 `CLKDIV`（`DIV_MODE="5"`）+ `ODDR` 造时钟 lane 的写法。本项目先走上边这条，真出问题再换——换的时候时钟 lane 的相位要重新对一次。

仿真直接跑**厂商行为模型**，所以 bit 顺序、DDR 行为、5× 关系都是 Gowin 的，不是我们自己写的模型。代价是 `prim_sim.v` 里有 `GSR.GSRO` 向上引用（Gowin 综合会自动插 `GSR`，Icarus 不会），`run.ps1` 会把它替换成 `1'b1` 后生成一份 `sim/build/prim_gw5a_iv.v`，仓库里不放厂商文件。

## 7. 仿真

```powershell
cd video_v\sim
.\run.ps1                    # 七个全跑，约 140 s（frame 一个占 120 s）
.\run.ps1 -Only top          # 只跑一个（timing | tmds | pattern | serializer | pll | top | frame）
```

最近一次结果：

```text
timing      640x480: frames=2 errors=0     800x600: frames=1 errors=0
            1,100,000 个时钟逐拍检查 x 递进、y 只在行尾 +1、de/hsync/vsync/
            line_start/frame_start 与 x/y 同拍、帧周期 == H_TOTAL*V_TOTAL
tmds        PASS control symbols
            PASS disparity reset after blanking
            PASS round trip + stage 1 transition bound + DC balance (2048 symbols)
            INFO peak running disparity 8, max transitions in one symbol 5
            PASS random stream round trip (4000 symbols)
pattern     ALL VIDEO_PATTERN TESTS PASSED（16 个条边界 + 3 个消隐采样）
serializer  PASS clock lane is 1111100000 at sample phase 1
            PASS lane 0 aligned: driven word 0 appears as decoded word 2 (lag 2 pixel periods)
            PASS all 298 overlapping decoded words match on 3 lanes
            PASS all four differential pairs are complementary
            INFO lane 0: 1513 transitions over 3040 bit times
pll         INFO 640x480: VCO 750.0 MHz -> pixel 25.0000 MHz, serial 125.0000 MHz, ratio 5.000000
            INFO 800x600: VCO 800.0 MHz -> pixel 40.0000 MHz, serial 200.0000 MHz, ratio 5.000000
            PASS both divider sets: clocks exact, 5 x ratio, VCO in range
top         PASS word grouping 4, clock lane is 1111100000
            INFO active line starts at word 800
            PASS all 640 pixels of the line decode to the bar pattern
            PASS blanking: 16 porch / 96 hsync / 48 back porch, vsync idle, channels agree
frame       INFO word phase 3 locked after 399 bit samples
            INFO frame anchored at the first active pixel (762 words in)
            PASS frame structure: 2 vsync / 33 back / 480 active / 10 front, x 800 words
            PASS all 307200 pixels of 480 lines decode to the bar pattern
            PASS hsync on columns 656..751 of every line, 160 words of blanking
            INFO 420761 words decoded, 4208004 bit samples, t=16882404000
```

serializer 的测法是：每 4 ns 采一次四条单端 lane，再把 10 bit 码字**解回来**。时钟 lane 送的常量在正确的采样相位下唯一能解成 `1111100000`（它十种旋转互不相同），用这个相位解三条数据 lane；lane 0 送的是 `37*i mod 1024`（1024 个值的一个排列），所以解码序列自己能对上号，不用猜原语有几拍延迟。

top 的测法不一样：它**跟着 5× 时钟采**（每个 `clk_pix5x` 沿后 2 ns 采一位，就是每位中间），拿到的是按位排好的比特流，只剩"10 bit 从哪切"这一个自由度——用时钟 lane 的十种旋转定出来。然后像显示器一样：先找第一条有效行的第一个像素，把 640 个像素解出来对彩条，再看后面 160 个消隐码字（前肩 16 / 行同步 96 / 后肩 48，这一行里 vsync 一直是空闲态）。

一开始的写法是在 2 ns 网格上搜"哪个采样相位唯一"，结果失败：时钟 lane 每个像素都送同一个码字，20 个相位里有 10 个都"看着对"——它只能定比特相位，定不了字边界。改成本地跟着 5× 时钟采之后这个二义性就消失了。

`frame` 不是再多看一行，而是**整帧当显示器用**：锁定字边界后，从第一个有效像素起连续解 525×800 个码字，把每一行的 640 个像素都对一遍彩条、160 个消隐码字都验一遍控制符号（三通道一致、hsync 只在第 656–751 列有效、视频行里 vsync 必须是空闲），最后把 525 行的类型排成一个序列，要求它**循环**等价于 `2 vsync / 33 消隐 / 480 有效 / 10 消隐`。这一条同时钉死了行长、帧长和 vsync 的位置，也只认这一种帧结构。锚在"第一个有效像素"而不是 vsync 上，是为了复位后一行就能开始判，不用等一整帧；循环判据保证转到哪一行开始都成立。

写这个 TB 时踩的坑是**移位方向**：`srx = {srx[8:0], ckp}` 把最新的一位放到 bit 0，而 `tb_hdmi_top` 的 `wd()` 约定 bit 0 是**最早**采到的那位。两边的字互为比特镜像，`tb_hdmi_top` 用相位 4、`frame` 在同一时刻锁定相位 8，`ck` 码字 `0x3e0` 两边都"对"，所以看不出错——但数据 lane 全解成镜像，锚点永远找不到。靠差分调试（同一个码字在两个 TB 里的下标对照）才定位到 `mine[p] = top[(2-p) mod 10]` 这个反射关系。现在统一成 `{新位, sr[9:1]}`。

另外顺手加了两条鲁棒性：`nsamp >= 300` 之后才允许锁定（`OSER10` 刚复位时时钟 lane 会在差 5 bit 的相位上短暂"像"对的），并要求同一相位连续命中 100 次。这两个条件都不是上面那个 bug 的原因，但都是对的，留着。

各层 TB 都做过变异测试确认"不是假绿"：

| 变异 | 结果 |
| --- | --- |
| stage 2 换回旧公式 | 每个 pass 报 +22，峰值 disparity 60 |
| hsync 改窄一拍 + line_start 偏一拍 | 133k 个错误 |
| lane 的 D0/D9 对调 | 时钟 lane 解不出来，数据 lane 0 个匹配 |
| top：红/蓝两路对调 | 第一个条边界 x=80 起全错（`00 ff ff` vs `ffff00`） |
| top：`c` 改成 `{hsync, vsync}` | 像素全对，消隐段 hsync 认不出来（0 个） |

`timing` 的检查从**第二条行同步**开始，因为 `x` 是 `hc` 打一拍得到的，复位释放后的第一拍会重复输出 `x=0`。这一拍不影响画面（所有输出仍然互相自洽），但检查器得跳过它。

## 8. 第 5 步：拼起来，然后交给综合器

`hdmi_top.v` 就是一条直线：

```text
clk_in ─► pll_hdmi ─┬─ clk_pix  ─► video_timing ─► 内容模块 ─► 3×tmds_encoder ─┐
                    │      │                        (c = {vsync,hsync})        │
                    │      └─────────────── de/hsync/vsync ────────────────────┤
                    └─ clk_pix5x ─────────────────────► hdmi_serializer ◄─────┘
                                                            └─► 4 对差分
```

### 8.1 两个复位域

`locked` 各自同步释放一次：像素域一拍给 `video_timing` 和三个编码器，5× 域一拍给 `OSER10.RESET`。不这么分开的话，25 MHz 的复位信号直接驱动 125 MHz 的 `OSER10.RESET`，静态时序上是一条真实的建立违例（PnR 实测 −1.6 ns），而且四个 lane 谁先释放是随机的。

### 8.2 同步极性：DVI 没有同步线

`video_timing` 的 `HSYNC_LEVEL` / `VSYNC_LEVEL` 在 `hdmi_top` 里默认改成 **1（高有效）**，和 640×480 常用的负极性相反。原因：DVI 没有 hsync/vsync 引脚，显示器是从控制符号里把同步"解"出来的，而控制符号只有"同步有效 / 同步空闲"两种状态。发成低有效的话，整个前肩都发成 `c=11`、行同步脉冲发成 `c=10`，接收端会读出一个位置错乱的同步。这个设计里这两根线不接任何引脚（没有 VGA 插座），所以极性参数可以按控制编码的需要来。集成 TB 就是这么抓到的——像素全对、消隐段 0 个 `c=00`。

### 8.3 综合 + 布局布线

```powershell
C:\Gowin\Gowin_V1.9.12.04_x64\IDE\bin\gw_sh.exe video_v\synth\run_syn.tcl
C:\Gowin\Gowin_V1.9.12.04_x64\IDE\bin\gw_sh.exe video_v\synth\run_pnr.tcl
```

GW5AST-LV138PG484AC1/I0，V1.9.12.04（下表是加了 `.cst` 引脚约束那次跑的结果；不加约束那次差 1 个 ALU、Fmax 略低，结论一样）：

| 项 | 结果 |
| --- | --- |
| 逻辑 | 399（230 LUT + 169 ALU），<1% |
| 寄存器 | 82，<1% |
| IOLOGIC | 8，其中 `OSER10` ×4 |
| I/O | 9 个端口，4 对 `LVCMOS33D` 输出 + 1 个输入 |
| I/O bank | bank 3 占 8 个（4 对差分），bank 4 占 1 个（`clk_in`） |
| 125 MHz 域（`CLKOUT0`）实际 Fmax | 1224 MHz，约束 125 |
| 25 MHz 域（`CLKOUT1`）实际 Fmax | 83.6 MHz，约束 25 |
| 建立 / 保持违例 | 0 / 0 |

两个只有综合器能告诉你的坑：

1. **VCO 500 MHz 越界**（见第 3 节），改成 750 MHz；
2. **`OSER10.RESET` 跨域**（见 8.1），改成 5× 域同步释放。

还有一条不用管的：`WARN (NL0002) The module "video_pattern" ... is swept in optimizing`。它说的是层次被拍平，不是逻辑被删——用一个把彩条换成常量的版本对比过，LUT 从 224 掉到 96、ALU 从 138 掉到 12，也就是说彩条的比较器和 24 位选择器确实进了网表。

### 8.4 时序报告怎么读

125 MHz 域里唯一的寄存器到寄存器路径就是 `rst5_sync` 那两级（slack 7.183 ns，占 8.000 ns 周期的一小半），1224 MHz 这个数就是它推出来的，**不代表串行器有多快**——`OSER10` 是硬核，它的 FCLK 路径根本不进这条统计。真正要盯的是 25 MHz 域：12 bit 计数器 + 3 个编码器的组合逻辑约 12.0 ns 一条路径（报告里 `u_timing/de_s0 → u_enc_red/cnt_5_s0`，data delay 11.87 ns），83.6 MHz 的上限对 25 MHz 是 3.3 倍余量。也就是说这个设计现在完全不是时序瓶颈，换 800×600 或者往里塞频谱/波形都还有很多空间。

## 9. 第 6 步：引脚约束、带约束的 PnR、整帧 TB

### 9.1 `.cst` 是怎么定的

- **引脚来源**：原理图 sheet 5（FPGA symbol），每个 TMDS 网络的球号直接写在图上（`BANK3_K17_IOR58A = DVI-A_D2.P` 等），四条差分对的 P/N 就是同一个 IO site 的 A/B 两半。
- **配对是硅片定的**：器件包数据 `data/device/GW5AST-138B/PBGA484A.json` 里这四对都标 `TRUELVDS`，所以 `.cst` 里只写 `IO_LOC`，不需要别的写法。
- **IO 标准**：bank 3 的 VCCO = 3.3 V（dock 的 VCCO* 轨，板上有 TP20..TP23 测试点），2.5 V 的真 LVDS25 单元在这个 bank 用不了，所以走**模拟 LVDS**——RTL 用 `ELVDS_OBUF`，约束写 `IO_TYPE=LVCMOS33D DRIVE=8`。板子本身也是按模拟方式接的（49.9 Ω 上拉到 +3.3VP + 100 nF 交流耦合到连接器），电流模式的 TLVDS 接不了这种端接。真要换 2.5 V 的板子，改四行 `IO_PORT` 成 `LVDS25`、再把 `ELVDS_OBUF` 换成 `TLVDS_OBUF`，别的地方不用动。
- **不加 `PULL_MODE`**：外部 49.9 Ω 网络已经定死了偏置，内部上拉会和 DVI 端的 3.3 V 打架。
- **只给 P 端写 `IO_PORT`、N 端只写 `IO_LOC`**：差分属性写在 A 端，B 端自动跟随。PnR 报告第 7 节的 `Diff Pair` 列会显示两两配对，可以拿来核对。
- **`clk_in` 在 V22**，是 SOM 上的 50 MHz 有源晶振（Y1）。V22 是 `IOB104B`，不是专用时钟引脚，所以 PnR 报 `PR1014`（"将使用通用布线资源驱动时钟"），现有 touch_audio 工程也是这样；50 MHz 走通用布线没问题，反正两个输出时钟都由 PLL 重新生成。
- 一个坑：`IO_LOC` 里的端口名必须和 Verilog 端口**逐字相同**，写错不会报错，只会让约束静默失效、引脚被自动分配。所以每次改完都要看 PnR 报告第 7 节 `Pinout by Port Name` 的 `Constraint` 列是不是全 `Y`。

验证结果（报告第 7 节）：9 个端口全部 `Constraint=Y`，四对 `LVCMOS33D`、drive 8、bank 3、VCCIO 3.3，`OSER10` 各自落在对应引脚的 IOLOGIC 里。

### 9.2 带约束的 PnR 抓到的一个"假"违例

引脚一落地，PCLK 就要走 1.3 ns 布线才到 IOLOGIC，而复位网络只有 0.2 ns。Gowin 于是报 4 个 **removal** 端点（−0.22 ~ −0.30 ns），意思是"复位比 PCLK 早到，所以在 PCLK 沿之前就释放了"。

这条任何 RTL 都满足不了：数字被 PCLK 的布线延迟主导，而 FCLK = 5×PCLK，把释放时刻挪整拍 FCLK 并不改变它相对 PCLK 的位置；挪回像素域更糟——那正是 8.1 里原来那条 −1.6 ns 的建立违例。所以在 `hdmi_top.sdc` 里对这一条写 `set_false_path`，并把代价写进注释：复位释放那一瞬间可能产生一个不确定码字，也就是 PLL 锁定后的第一个像素，而那时候显示器还没锁上时钟、屏幕上什么都没有；RESET 电平之后不再变化，不可能影响任何真正显示的像素。（释放时刻放在 5× 域这件事本身就是照 Gowin 自己串行器示例的写法。）

改完再跑：`Setup Violated Endpoints 0`、`Hold 0`、TNS 全 0，SDC 那条 false path 在报告 3.8 里标 `Actived`。

读报告时注意两个 Gowin 的怪癖：

1. "Numbers of Hold Violated Endpoints" 会把 removal 端点也算进那个表头，第一次看容易当成保持违例；真正的判据是 2.4 节的 TNS 表（全 0）；
2. `No timing paths to get frequency of clk_in!` 是正常信息——`clk_in` 只驱动 PLL，没有寄存器，用不着推 Fmax。

### 9.3 上板前的验收顺序

现在是"带约束编译通过 + 整帧仿真绿"，还差最后一次硬件验证。上板时按这个顺序看，出问题也按这个顺序怀疑：

1. 只烧 `video_v` 的 bitstream（别动主工程），显示器接 DVI/HDMI 输入；
2. 有画面 → 8 条彩条满屏、边界锐利、不闪；
3. 花屏/闪 → 先怀疑 IO 标准和端接（9.1），再怀疑时钟 lane 的相位；
4. 显示器报"无信号" → 先量 4 对的共模（~3.3 V）和差分幅度（~300 mV 峰峰），再看 `locked` 有没有起来。

## 10. 下一步（第 7–8 步）

1. **上板出彩条**（9.3 的清单）；
2. 换内容模块：`u_content` 换成频谱/波形/李萨如，接口契约见第 4 节，只动一个实例；
3. 换 800×600：`pll_hdmi` 的分频（第 3 节表）+ `video_timing` 参数，注意两个 TB 里的 640×480 常数要一起改。

`video_v/synth/prj/` 和 `sim/build/` 都不进仓库（`.gitignore` 里已经排除）。
