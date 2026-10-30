# 蓝牙 App ↔ FPGA 串口协议

- 版本:v2(2026-10-30)
- 状态:**待队友确认第 10 节的 4 项**
- 适用:HC-05(经典蓝牙 SPP 模块)+ 自研安卓 App
- 对应赛题条目:拓展 3「LED 演奏指引」、拓展 4「在线曲谱下载 / 演奏键位自定义 / 演奏录音回传」、核心评分规则 3「测试模式现场验证」

本文档是 **App 端和 RTL 端唯一的接口约定**。两边都按这一份写,出了问题先回来对这里。

> **v2 变更**:按 2026-10-30 的决定补入 —— 录音回传(`K`/`KO`)为必做、曲谱来源走「预设保底」、
> 吉他音色 7 放开、TX 走双路、新增键位自定义(`KEY`)。第 1.1 节补了与队友原型的逐条对照。

---

## 1. 物理层

| 项 | 值 |
| --- | --- |
| 波特率 | **115200** |
| 串口格式 | 8 数据位 / 无校验 / 1 停止位(8N1) |
| 模块 VCC | **5V**(模块丝印 `Power: 3.6V-6V`,3.3V 低于下限,不能用) |
| 模块逻辑电平 | 3.3V(丝印 `LEVEL: 3.3V`),与 FPGA IO 直连,**不加电平转换** |
| 模块 TXD | → FPGA **AB21**(PMOD1 第 9 脚) |
| 模块 RXD | → FPGA **AB22**(PMOD1 第 10 脚) |
| GND | 共地 |
| MODULE EN | 进 AT 模式用;正常通信悬空即可 |

> 接线方向别接反:**模块的 TXD 接 FPGA 的接收脚**,不是 TXD 接 TXD。
>
> HC-05 出厂通信波特率多为 9600。改法:EN 拉高后上电,灯变 2 秒慢闪即进入 AT 模式,
> 发 `AT+UART=115200,0,0`。不同固件的 AT 模式波特率不同,没反应时依次试 9600 / 38400 / 115200。

### 1.1 与队友原型(`蓝牙模块与安卓app/`)的对照

她的原型已经把物理层定死了,**本文档第 1 节和她的 cst 完全一致**,不用再讨论:

| 项 | 她的原型 | 本文档 |
| --- | --- | --- |
| 接收脚 | `hc05_rx → AB21`,注释 `// FROM HC-05 TXD` | 一致 |
| 发送脚 | `hc05_tx → AB22`,注释 `// TO HC-05 RXD` | 一致 |
| 波特率 | `parameter BAUD=115200` | 一致 |
| 电平 | `IO_TYPE=LVCMOS33`,RX 上拉、TX `DRIVE=4` | 一致 |

**她的原型里没有任何命令格式**。`hc05_loop_top.v` 开头自己注明
`// BT02: raw electrical loopback, not a UART decoder or application protocol`,
`assign hc05_tx = hc05_rx;` 只是把收到的电平原样吐回去;`hc05_report.v` 每秒外发一行固定的
`BT02 RAW_LOOP RX=AB21 TX=AB22`。所以**本文档是从零开始的第一版协议,不会和已有设计冲突**。

### 1.2 发送走两路,互不干扰

板子上有**两个独立的串口出口**,协议只用其中一个,另一个保持现状:

| 出口 | 引脚 | 用途 | 谁在驱动 |
| --- | --- | --- | --- |
| USB 调试口 | **U15**(`FPGA_UART.TX`) | 插 USB 后在电脑串口助手里看 | `music_status_report`,每 0.1 s 一行 `MUSIC ...` |
| **蓝牙口** | **AB22** | 本文档的全部上行消息 | **新增**,`bt_tx_out` |

```verilog
// 两路各有一个 uart_tx 实例,不要共用一个输出
uart_tx #(.BAUD(115200)) u_usb_tx (.start(usb_start), .data(usb_data), .tx(uart_tx_out), ...);
uart_tx #(.BAUD(115200)) u_bt_tx  (.start(bt_start),  .data(bt_data),  .tx(bt_tx_out),  ...);
```

**为什么不用一路**:手机上会一直收到 `MUSIC R=1 E=0 C=0 ...` 这种调试行,
夹在 `OK` / `PONG` 中间很难看,给评委演示时尤其糟。分开之后**手机上干净,电脑上照旧有调试信息**。

代价是多一个 `uart_tx` 实例(资源可忽略)。

> 顺带:`src/top.v` 现在只有 `uart_tx_out` 一个出口,**没有任何接收端口**,
> `uart_rx.v` 模块也不存在。所以「听」这一半是从零开始。

---

## 2. 行格式

所有消息都是**一行一条、纯 ASCII 文本**。

```
命令字[,参数1[,参数2...]]\n
```

| 规则 | 说明 |
| --- | --- |
| 行尾 | 只认 `\n`(0x0A);收到 `\r`(0x0D)**直接忽略** |
| 分隔符 | 半角逗号 `,` |
| 命令字 | 全大写;查询类命令字以 `?` 结尾 |
| 数字 | 十进制,不要求补零 |
| 负数 | 可带前导 `-`,仅 `O` 命令用得到 |
| 空行 | 忽略 |
| 单行长度上限 | **64 字节**(含换行),超出丢弃并回 `ERR,4` |

**为什么用文本而不是二进制**:调试时任何一个串口助手都能直接看到 `V,96`,
出问题不用查十六进制表;蓝牙 SPP 本身是可靠传输,不需要校验和;
带宽实测够用(见第 9 节)。

**App 端注意**:即使按第 1.2 节分了两路,仍建议**忽略所有不认识的回包行**,
防的是以后有人把两路并成一路,或者别的模块共用这条线。

---

## 3. 下行命令(手机 → 板子)

### 3.1 通用控制

| 命令 | 参数 | 范围 | 含义 | 板子回 |
| --- | --- | --- | --- | --- |
| `PING` | — | — | 探测链路 | `PONG` |
| `T,n` | 音色编号 | 0–5、7 | 切换音色 | `OK` |
| `V,n` | 主音量 | 0–127 | 设绝对音量 | `OK` |
| `O,n` | 八度偏移 | −2 – +2 | 设八度档 | `OK` |
| `F,n` | 效果器 | 0–3 | 0=干声 1=延迟 2=混响 3=合唱 | `OK` |
| `B,n` | 颤音 | 0 / 1 | 0=关 1=开 | `OK` |
| `M,n` | 测试模式 | 0 / 1 | 0=退 1=进 | `OK` |
| `L,n` | LED 演奏指引 | 0 / 1 | 0=关 1=开 | `OK` |
| `S,n` | 播放 | 0–3、8 | 0–3 内置曲目;8=下载槽 | `OK` |
| `X` | — | — | 停止播放 | `OK` |

**`T,n` 的说明**

- 0–5 是六个常规音色,和按键 3 的循环一致
- 7 是吉他物理建模音色。`guitar_engine.v` 已经在 `src/physical/`,但**还没接进顶层混音 mux**。
  在接进去之前选 7 会**静音**——这条把握在她手里,协议先写上,App 端等接通再放开
- 6 是测试音色,只在测试模式下由硬件强制使用,不对外开放

**`F,n` 的实现注意(重要)**

`effect_mode` 是 `effect_control_v2` 的**输出**,不是输入,不能直写。而且 `F,0` 不是
「设 mode=0」,而是「置 bypass」——那个模块里干声由 `bypass` 单独表示。模块需要加一个输入:

```verilog
// effect_control_v2 新增
input wire       ext_set,
input wire [1:0] ext_value;      // 0=干声 1=延迟 2=混响 3=合唱

// 内部:
if (ext_set) begin
    bypass        <= (ext_value == 2'd0);   // 0 号:直接置干声
    selected_mode <= (ext_value == 2'd0) ? selected_mode : ext_value;
    requested_mode<= ext_value == 2'd0 ? 2'd0 : ext_value;
end
```

另外音色/音量/八度/效果器**都受第 5.3 节的「最后动的赢」仲裁**。

### 3.2 曲谱下载

| 命令 | 参数 | 范围 | 含义 | 板子回 |
| --- | --- | --- | --- | --- |
| `SONG,fpt,count` | `fpt`=每 tick 采样数<br>`count`=音符条数 | fpt 200–2000<br>count 1–200 | 开始下载 | `RDY` |
| `N,pitch,dur,vel` | 音高 / 时长 / 力度 | pitch 0–127<br>dur 1–255<br>vel 0–31 | 一个音符 | 不回 |
| `R,dur` | 时长 | 1–255 | 一个休止 | 不回 |
| `END` | — | — | 提交 | `DONE,count` |

**`fpt` 怎么算**:不进 BPM,直接进"每个 tick 多少个采样",这样 FPGA 里不用放除法器。

```
fpt = 60000 / BPM
```

| BPM | 60 | 75 | 100 | 120 | 150 | 200 |
| --- | --- | --- | --- | --- | --- | --- |
| fpt | 1000 | 800 | 600 | 500 | 400 | 300 |

**起始时间由 FPGA 自己累加**,App 不用算"这个音在第几拍":

```
start = 0
N,pitch,dur,vel  →  存事件 {start, dur, pitch, vel};start += dur
R,dur            →  不存事件;start += dur
```

**为什么是单声部**:`sequencer_core` 内部只有一个 `active_key` / `active_end`,
同一时刻只能响一个音。所以下载的曲谱是**旋律**,不是和弦。要做和弦需要改音序器,不在本次范围。

**时长单位**:1 tick = 1/48 拍。`dur=48` 是一拍,`dur=96` 是两拍,上限 255 tick ≈ 5.3 拍。

**下载槽**:固定用 `song_sel == 4'd8`。内置 ROM 占 0–3,不会冲突。

**曲子从哪来(已定:预设保底)**

App 先做「内置 3–4 首,选一首发送」,这是保底方案,能完整演示下载通路。
有余力再加「手机上现场画旋律」——板子那边**完全不用改**,因为板子只认 `N` / `R` 这些数字,
不知道手机上是格子还是五线谱。

所以 `R`(休止)命令即使在预设方案里用不上也**保留**,它是现场编辑方案的必要前提。

> 现场编辑的真正价值:评委最提防「预录音频播放」。能当场画一首、20 秒传过去、板子立刻放出来,
> 是**不靠嘴地证明**核心规则 3 的「验证无预录音频播放行为」。

**音高范围的前提**:`N,pitch` 写的是 0–127,但仓库里 `sequencer_core.v` 有**两份**:

| 文件 | 提交 | 注释声明的音高范围 |
| --- | --- | --- |
| `src/sequencer/sequencer_core.v` | `cbfa228` | 「只允许落在 BASE_NOTE..BASE_NOTE+11」(即 60–71) |
| `wip/sequencer/sequencer_core.v` | `7311f26` | 「绝对 MIDI(0..127),不限于…」 |

**用哪份由队友定**(见第 10 节)。用 `src/` 那份的话,`N,pitch` 实际只能填 60–71。

### 3.3 键位自定义

| 命令 | 参数 | 范围 | 含义 | 板子回 |
| --- | --- | --- | --- | --- |
| `KEY,idx,pitch` | 键号 / 音高 | idx 0–11<br>pitch 0–127 | 把第 idx 个触摸键改成弹 pitch | `OK` |
| `KEY?` | — | — | 读回全部 12 个键 | `KEYS,p0,…,p11` |

**现状**:12 个触摸键是**综合时焊死**的(`src/touch_note_mapper.v:95-104`):

```verilog
localparam [6:0] KEY_NOTE = BASE_NOTE + key_index;   // 键 i = 60+i
assign note_ids[key_index*7 +: 7] = KEY_NOTE;
```

也就是键 0=60(C4)、键 1=61、…… 键 11=71(B4),连续半音。烧进 FPGA 后改不了。

**改成可写表**(见第 5.6 节)之后就能运行时改。三个典型用法:

1. **换调**:整组平移两个半音,12 个键变成 D 大调
2. **换音阶**:排成五声音阶,**随便按都不走调**——评委说不会弹琴时,这一招最好用
3. **打击垫**:映射到鼓组音区(MIDI 35–50)

**复位默认值必须是 60–71**,和现在完全等价,不能因为加了这个功能改变现状。

**12 条 `KEY` 命令**才 120 字节左右,App 端不用另设「一键切音阶」的复合命令,循环发 12 条即可。

---

## 4. 上行消息(板子 → 手机)

| 消息 | 含义 |
| --- | --- |
| `PONG` | `PING` 的应答,用于确认链路和波特率 |
| `OK` | 命令已接受 |
| `RDY` | 已进入下载态,可以开始发 `N` |
| `DONE,n` | 下载完成,共 n 个音符 |
| `KEYS,p0,…,p11` | `KEY?` 的应答,12 个键当前的音高 |
| `ERR,c` | 出错,`c` 见下表 |
| `K,pitch,vel,ms` | 演奏记录:**起音** |
| `KO,pitch,ms` | 演奏记录:**释音** |

### 错误码

| 码 | 含义 |
| --- | --- |
| `1` | 数值越界(例:`V,200`、`KEY,12,60`) |
| `2` | 未知命令(例:`Q,1`) |
| `3` | 状态不对(例:没发 `SONG` 就发 `N`) |
| `4` | 单行超过 64 字节 |
| `5` | 下载超时(3 秒内没收到下一个字节) |

**出错一律不改变板子状态,且绝不卡死。** 现场评委乱按、手机掉线,板子必须还活着。

### 演奏记录 `K` / `KO`

每一次**触摸键起音**发一条 `K`,每一次**释音**发一条 `KO`。

| 字段 | 范围 | 来源 |
| --- | --- | --- |
| `pitch` | 0–127 | `key_notes[i*7 +: 7]`(经过键位表、八度、力度之后的值) |
| `vel` | 0–31 | `key_velocities[i*7 +: 7]` 右移两位 |
| `ms` | 0–4294967295 | 32 位毫秒计数器,复位清零 |

**为什么同时发释音**:只有起音的话,回放出来所有音都一样长,听不出演奏。
有 `K`+`KO` 才能配对出真实时值。

**要不要开关**:不做开关,**一直发**。App 不记录时直接丢弃即可,少一条命令少一处状态。
带宽见第 9 节,不构成压力。

**用途**:官方拓展 4 的「演奏录音回传」。App 收到后可以回放、可以导出成 `SONG/N/R`
格式再传回板子——**同一块板子,自己记、自己放**。

---

## 5. 信号对照表(给队友)

**这一节是本文档的核心。**它把每条命令对到 `top.v` 里一个真实存在的信号,
以及"现在是谁在驱动它"。

### 5.1 已经被按键/编码器占用的信号

| 功能 | 命令 | 真实信号 | 位宽 | 现在谁驱动 | 要改什么 |
| --- | --- | --- | --- | --- | --- |
| 音色 | `T` | `timbre_sel` | [2:0] | `timbre_control` ← 按键3 | 加 `ext_set`/`ext_value` |
| 主音量 | `V` | `master_volume` | [6:0] | `volume_control` ← 编码器 | 同上 |
| 八度 | `O` | `octave_offset` | signed [7:0] | `octave_control` ← 按键1/2 | 同上 |
| 效果器 | `F` | `effect_control_v2.effect_mode` | [1:0] | 按键5 / 按键6(旁通) | 加 `ext_set`/`ext_value`,见 3.1 |
| 颤音 | `B` | `vibrato_held` | 1 | 按键7(按住) | 改成 `vibrato_held \| bt_vibrato` |
| 键位表 | `KEY` | `touch_note_mapper.note_ids` | 12×7 | **组合逻辑,综合时焊死** | 改成可写表,见 5.6 |

### 5.2 还没接进顶层、或者根本不存在的

| 功能 | 命令 | 真实信号 | 现状 |
| --- | --- | --- | --- |
| 测试模式 | `M` | `test_mode` | **RTL 在 git 历史里,现行 `src/` 没有** |
| LED 演奏指引 | `L` | `led_guide.auto_play` | `led_guide.v` 在 `src/led/` 但**未接 top** |
| 播放/选曲 | `S` | `song_sel` / `auto_play` / `restart_pulse` | 音序器**未接 top** |
| 下载槽 | — | `song_sel==8` 新分支 | **不存在,要新写** |
| 演奏记录 | `K`/`KO` | `key_on` / `key_off` / `key_notes` / `key_velocities` | 信号都有,回传逻辑**要新写** |
| 串口接收 | 全部 | `uart_rx` + `bt_tx_out` | **两个都不存在,AB21/AB22 也不在 `src/touch_audio.cst` 里** |

### 5.3 冲突仲裁规则:**最后动的赢**

**已拍板。**按键和手机都能改同一个参数,谁最后操作就以谁为准。

实现方式(**推荐**):给每个控制模块加两个输入,让模块自己是唯一的状态源,
不要在外面再套一层寄存器(否则内部状态会和外部覆盖值不同步)。

以 `timbre_control` 为例:

```verilog
module timbre_control #(...) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       timbre_press,     // 原有:按键事件
    // ---- 新增 ----
    input  wire       ext_set,          // 蓝牙要写入,单周期脉冲
    input  wire [2:0] ext_value,        // 蓝牙给的值
    output reg  [2:0] timbre_sel
);
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            timbre_sel <= DEFAULT_TIMBRE;
        else if (ext_set)                   // 蓝牙最近一次操作
            timbre_sel <= ext_value;
        else if (timbre_press)              // 按键最近一次操作
            timbre_sel <= <原有循环逻辑>;
    end
endmodule
```

`volume_control`、`octave_control`、`effect_control_v2` 照同样方式改。

> 同一拍内两者同时发生的情况:上例按键优先。实际不会遇到,不用特别处理。

### 5.4 颤音规则:**两边取或**

**已拍板。**

```verilog
// 原来
.vibrato_enable(vibrato_held)

// 改成
.vibrato_enable(vibrato_held || bt_vibrato)
```

`bt_vibrato` 是协议 `B,1` / `B,0` 锁存出来的寄存器,复位为 0。

所以:手机开了就一直颤;手机没开但按住键也颤;两边都没动就不颤。

### 5.5 测试模式:从历史恢复

文件在提交 `a23e46c` 里存在,被 `7d7b43d 更新 src 源码` 整目录替换掉了。

```bash
git show a23e46c:fpga_music/src/controls/test_mode_control.v > fpga_music/wip/controls/test_mode_control.v
```

**可以直接复用**,它不依赖任何被重写过的模块。端口:

```
input  clk, rst_n
input  timbre_held, vibrato_held     // 两个键是否被按住
input  [2:0] timbre_sel_in
output test_mode
output [2:0] timbre_sel_out          // 测试模式下强制为 TEST_TIMBRE(3'd6)
output fx_bypass                     // 测试模式下应为 1
output vibrato_disable               // 测试模式下应为 1
```

接进顶层需要处理三件事:

1. **`timbre_held` 现在没有。** 顶层只有 `timbre_press`(按一下的脉冲)。
   要从 `button_event` 把 `held` 引出来。
2. **组合键要重新选。** 原文档写的是 T18+U21,但那是旧排布
   (现在 T18 是八度+,U21 是八度−)。**选哪两个键需要队友定**。
3. **和蓝牙的 `M` 命令合并**:

```verilog
// 组合键切换 和 蓝牙命令 都写同一个寄存器
always @(posedge clk or negedge rst_n) begin
    if (!rst_n)              bt_test_mode <= 1'b0;
    else if (bt_test_cmd)    bt_test_mode <= bt_test_value;
end

wire test_mode_all = test_mode_key | bt_test_mode;
```

`fx_bypass` 也要和现有的 `button_fx_bypass_s` 取或。

### 5.6 键位表:从 `localparam` 改成可写

**现状**(`src/touch_note_mapper.v:95-104`):

```verilog
// 每个触点的音符和力度采用固定映射，不需要运行时查表或额外时钟。
genvar key_index;
generate
    for (key_index = 0; key_index < 12; key_index = key_index + 1) begin : g_key
        localparam [6:0] KEY_NOTE = BASE_NOTE + key_index;
        localparam [6:0] KEY_VELOCITY = FIXED_VELOCITY;
        assign note_ids[key_index*7 +: 7] = KEY_NOTE;
        assign velocities[key_index*7 +: 7] = KEY_VELOCITY;
    end
endgenerate
```

**改成**:

```verilog
reg [6:0] key_table [0:11];          // 12 个可写槽,复位成 BASE_NOTE+0..11

assign note_ids[key_index*7 +: 7] = key_table[key_index];
assign velocities[key_index*7 +: 7] = FIXED_VELOCITY;   // 力度不变

// 复位
integer k;
for (k = 0; k < 12; k = k + 1) key_table[k] <= BASE_NOTE + k;   // = 60..71,和现在等价
```

12×7 位,用 12 个寄存器或一块小 LUTRAM 都行,资源可忽略。

**`KEY,idx,pitch` 就是写 `key_table[idx]`,`KEY?` 就是把 12 个字拼成一行发出去。**

#### 坑:和 LED 指引的槽位错位

`wip/sequencer/note_map.v` 是这样定位灯位的:

```verilog
slot = note % 12;        // 60→0, 61→1, 62→2 ...
```

它假设「槽位号 = 键号」,**只有 12 个键是连续半音时才成立**。

一旦把键 0 改成弹 62,`note_map` 算出 62 落在槽 2,LED 就去亮**第 2 个键**,
但真正能弹这个音的是**第 0 个键**——指引指错了。

**绕法**:把 `note % 12` 换成「在这 12 个键里查一遍,谁的表项等于这个音高」:

```verilog
// 12 个比较器,纯 LUT,不占时序
for (i = 0; i < 12; i = i + 1)
    if (key_table[i] == note) guide_slot = i;
```

这个改动落在 `note_map.v` / `led_guide.v` 里,是队友的模块,需要她点头。

**在改之前**:键位表和 LED 指引**不要同时用**。演示时二选一。

#### 坑:和八度控制叠加

`top.v` 里的信号链是:

```
touch_note_mapper(key_notes) → octave_control → velocity → music_voice_allocator
```

所以最终音高 = **键表值 + 八度偏移×12**。两者不冲突,但 App 显示时要分开,别让用户以为是同一个东西。

键表默认留在 60–71 中间就不会越界;设到 0 或 127 附近再叠加 ±2 八度有可能超出 0–127。

---

## 6. 状态机与异常处理

```
        ┌──────────────────────────────────────────┐
        │                IDLE                      │
        │  PING/T/V/O/F/B/M/L/S/X/SONG/KEY/KEY?    │
        └───────┬──────────────────▲───────────────┘
      SONG      │                  │ END → 写 valid=1
                ▼                  │       回 DONE,n
        ┌──────────────────────────────────────────┐
        │              DOWNLOAD                    │
        │  N / R / END / X(中止)                   │
        │  其余命令(含 KEY)回 ERR,3                │
        └──────────────────────────────────────────┘
```

| 情况 | 处理 |
| --- | --- |
| 下载态收到控制命令(如 `V,80`) | 回 `ERR,3`,不执行 |
| 下载态收到 `X` | 中止下载,丢弃本次数据,**保留上一首**,回 `OK` |
| 下载中途 3 秒没收到字节 | 中止,回 `ERR,5` |
| 收到 `END` 但 `count` 和实际收到的音符数不符 | 以实际收到的为准,回 `DONE,<实际数>` |
| 手机断开 | **不停播**,当前曲目放完,继续响应按键 |
| 上电默认 | 键表 = 60–71;下载槽无效(`valid=0`),`S,8` 回 `ERR,3` |
| 收到 `KEY?` | 回 `KEYS,60,61,…,71`(当前实际值,不是复位值) |

**下载槽的写入方式**:一块 256×36 的可写 BSRAM,加一个 `valid` 标志。
BSRAM 上电内容是随机的,所以**不能靠初始化**,只能靠复位时把 `valid` 清 0,
`END` 到了才置 1。`valid=0` 时音序器按"空槽"处理。

---

## 7. 不归协议管的部分(明确边界)

写在文档里,是为了防止后续无谓地往协议里加东西。

| 项 | 为什么不走协议 |
| --- | --- |
| 12 个触摸键、FSR 力度、滑杆、编码器、7 个按键 | 全部本地实时处理,加一轮串口只会**增加延迟**,和"≤5 ms"的评分项直接冲突 |
| 音量/音色的**相对**增减 | 手机只发绝对值,相对调节在 App 里算好再发 |
| 音频数据(PCM/波形) | **绝对不下传**。只传音符事件,合成永远在 FPGA 里做 —— 这是合规的底线 |
| LCD 状态屏、HDMI 画面 | 本地渲染,协议不涉及 |
| 原样回环测试(`assign hc05_tx = hc05_rx`) | 她的 `hc05_loop_top.v` 是电气自测,正式固件里要去掉,否则会把自己的输出灌回自己 |

---

## 8. 一次完整会话示例

```
手机 → PING
板子 → PONG
手机 → V,96
板子 → OK
手机 → KEY,0,62              ← 整组改成 D 大调(还需再发 11 条)
板子 → OK
手机 → KEY?
板子 → KEYS,62,63,64,65,66,67,68,69,70,71,72,73
手机 → SONG,500,42           ← BPM 120,42 个音符
板子 → RDY
手机 → N,60,48,20            ← Do,一拍
手机 → N,62,48,20            ← Re,一拍
手机 → R,48                  ← 休一拍
手机 → N,64,96,24            ← Mi,两拍
   ...(重复到第 42 个)
手机 → END
板子 → DONE,42
手机 → S,8
板子 → OK
   —— 板子开始播放,LED 灯带逐音亮起 ——
手机 → F,2                   ← 切到混响
板子 → OK
手机 → M,1
板子 → OK
   —— 进测试模式,频谱上出现 32 个峰 ——
   —— 有人弹琴,手机收到:
板子 → K,60,20,1534
板子 → KO,60,1820
```

---

## 9. 带宽估算

一条 `N,60,48,20` 是 11–13 字节。200 个音符约 2.6 KB。

| 波特率 | 传完一首 |
| --- | --- |
| 9600 | 约 2.7 s |
| 115200 | 约 0.23 s |

`K` / `KO` 各约 14–17 字节。人手最快每秒十几个音、每个音一进一出,
按每秒 30 行算约 **500 字节/秒**,115200 下占用约 **4%**。不构成压力。

---

## 10. 待确认事项(只剩 4 条)

| # | 事项 | 找谁 | 卡不卡开发 |
| --- | --- | --- | --- |
| 1 | **`sequencer_core.v` 用 `src/` 旧版还是 `wip/` 新版** | 队友 | 不卡,但决定 `N,pitch` 能不能真用 0–127 |
| 2 | 测试模式的**组合键**改选哪两个键 | 队友 | 不卡 |
| 3 | `note_map.v` 的槽位改成查表(第 5.6 节的坑) | 队友 | 不卡,但键位自定义和 LED 指引会互相干扰 |
| 4 | 扩展板上蓝牙的 **5V 从哪个针取**,写进接线表 | 队友 / 上板测 | 不卡 |

> 以下两条已经解决,不用再问:
> - **AB21/AB22 方向和波特率** —— 她的 `蓝牙模块与安卓app/tang_mega_138k.cst` 已经定死,和本文档一致
> - **`F,n` 各档含义** —— 从 `effect_control_v2.v` 读出:0 干声 / 1 延迟 / 2 混响 / 3 合唱

---

## 11. 相关文件

| 文件 | 说明 |
| --- | --- |
| `src/top.v` | 顶层,队友维护 |
| `src/touch_note_mapper.v` | 12 键 → 音高,键位表要改这里 |
| `src/controls/timbre_control.v` | 音色,`ENABLE_GUITAR` 在这 |
| `src/controls/volume_control.v` | 音量 |
| `src/octave_control.v` | 八度 |
| `src/fx/effect_control_v2.v` | 效果器,`F,n` 对应 `selected_mode` + `bypass` |
| `src/uart_tx.v` | 发送器,115200 已配好,直接用 |
| `src/music_status_report.v` | 现在占着 U15 的调试输出,第 1.2 节要保持 |
| `src/sequencer/note_merge.v` | 键盘事件与音序器事件合流 |
| `src/sequencer/song_control.v` | 按键选曲(蓝牙 `S` 命令要覆盖它) |
| `src/led/led_guide.v` | 12 灯指引,`auto_play` 即协议 `L` / `S` |
| `wip/sequencer/sequencer_core.v` | 走带,下载槽要在这里加读路径 mux |
| `wip/sequencer/note_map.v` | 音高 → 槽位,第 5.6 节的坑在这 |
| `wip/sequencer/song_rom.v` | 内置四首(自动生成,勿手改) |
| `蓝牙模块与安卓app/` | 队友的蓝牙电气原型(cst 可参考) |
| `docs/lcd_handoff.md` | LCD 状态屏交接 |
| `docs/test_mode_handoff.md` | 测试模式交接 |
| `docs/led_guide_handoff.md` | LED 指引交接 |
