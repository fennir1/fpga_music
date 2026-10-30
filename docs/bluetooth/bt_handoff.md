# 蓝牙 App 接入说明 — `bt_top` 交接

- 日期：2026-10-31
- 协议正本：`docs/bluetooth/bt_protocol.md`（v2）
- 状态：**RTL 全部写完，13 个 testbench 全过（含一个端到端用例），还没接进 `top.v`**
- 对应赛题：拓展 3「LED 演奏指引」、拓展 4「在线曲谱下载 / 演奏键位自定义 / 演奏录音回传」

> 所有新代码在 `fpga_music/wip/bt/`，没有进 `src/`。原因和 `led_guide_handoff.md`
> 一样：`src/` 留给定稿代码，这一套等 `top.v` 接好、上板验过再整体搬。

---

## 1. 一句话

`bt_top` 是 **带蓝牙的 `sequencer_core`**：12 槽输出、走带状态这些对外端口
和原来一模一样，另外多出两个串口引脚和一路触摸键输入。

所以 `top.v` 的改法只有一条：**把本来要接 `sequencer_core` 的地方换成 `bt_top`**，
剩下的 `note_merge` / `led_guide` / allocator 一行都不用动。

```
手机 ──115200──> AB21 ──> uart_rx ─> 攒行 ─> 解析 ─┬─> bt_song_writer ─> 下载槽 RAM
                                                    └─> bt_cmd_apply  ─> 播放/键位/音色…
                                                                              │
   ┌──────────────────────────────────────────────────────────────────────────┘
   │
   └─> sequencer_core ─┬─> seq_gate/on/notes/vels ──> note_merge ──> allocator（原样）
                       ├─> tick/beat/song_end ──> led_guide / LCD
                       └─> tick ──> bt_status_snapshot ─┐
   触摸键 12 槽 ─────────────────────> bt_note_monitor ─┤
   控制应答 ───────────────────────────────────────────┤
   下载应答 ───────────────────────────────────────────┤
                                                 bt_up_arb ─> bt_uplink_fmt ─> bt_tx_arb ─> AB22
```

---

## 2. 文件

全部在 `fpga_music/wip/bt/`，除了最后三行：

| 文件 | 作用 | 验证 |
| --- | --- | --- |
| `uart_rx.v` | 115200 8N1 收，两拍中值采样 | `tb_uart_rx` |
| `bt_line_buf.v` | 字节攒成一行，64 字节，超长置 `overrun` | `tb_bt_parse` |
| `bt_cmd_parse.v` | 一行文本 → 命令字 + 4 个整数参数 | `tb_bt_parse` |
| `bt_song_writer.v` | 曲谱下载会话（`SB`/`E`/`SE`/`SA`） | `tb_bt_song_writer` |
| `bt_song_ram.v` | `song_rom` 的替身，多一个写口，槽 8 可写 | `tb_bt_song_ram` |
| `bt_song_info.v` | `song_info` 的替身，槽 8 的信息从下载会话来 | `tb_bt_song_info` |
| `bt_cmd_apply.v` | 其余控制命令 → 脉冲 + 数值；管 `song_sel`/`run`/`restart` | `tb_bt_cmd_apply` |
| `bt_key_table.v` | 12 键音高表，复位 = 60..71 | `tb_bt_key_table` |
| `bt_note_monitor.v` | 12 槽起音/收音 → `K` / `KO` 上行 | `tb_bt_note_monitor` |
| `bt_status_snapshot.v` | 每 500 ms 一行 `STATE,run,song,tick` | `tb_bt_status_snapshot` |
| `bt_up_arb.v` | 四个上行源按消息仲裁 | `tb_bt_up_arb` |
| `bt_uplink_fmt.v` | 消息 → ASCII 行 | `tb_bt_uplink_fmt` |
| `bt_tx_arb.v` | 字节流 → `uart_tx` 的 `start` 脉冲 | `tb_bt_tx_arb` |
| **`bt_top.v`** | 上面全部串起来 | **`tb_bt_top`（端到端）** |
| `wip/sequencer/sequencer_core.v` | 加了一个 `USE_BT_RAM` 参数和下载写口 | `sim/tb_sequencer_core` 仍 PASS |
| `wip/sequencer/song_rom.v`、`note_map.v` | 音序器原来那两个，没改 | 同上 |
| `src/uart_tx.v` | 定稿的发，直接复用 | 原有 |

自测（在 `fpga_music/fpga_music/wip/bt` 下）：

```bash
bash run_tb.sh          # 13 个用例，最后一行 pass=13 fail=0
```

`tb_bt_top` 是唯一一个**从串口比特打到串口比特**的用例：TB 按 115200 把字符一位位
打进 `bt_rx`，中间走完收/解析/下载/走带/回显/组包/发送，再把 `bt_tx` 解码回来逐行比对。
跑一次约 20 秒。它覆盖的顺序是 PING → KEY → 下载 3 个音 → 播放槽 8 → 停止 → 触摸键回显 → 状态行。

---

## 3. 顶层接线

### 3.1 引脚（`touch_audio.cst`）

```tcl
IO_LOC "bt_rx" AB21;
IO_PORT "bt_rx" IO_TYPE=LVCMOS33 PULL_MODE=UP DRIVE=4 BANK_VCCIO=3.3;
IO_LOC "bt_tx" AB22;
IO_PORT "bt_tx" IO_TYPE=LVCMOS33 PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;
```

RX 上拉：模块没上电/没配对时线上是浮空的，上拉能少一串假起始位。

### 3.2 例化（`top.v`）

```verilog
// ---- 蓝牙 ----（HC-05：模块 TXD → AB21，模块 RXD → AB22）
wire        bt_rx, bt_tx;
wire [11:0] seq_gate, seq_on, seq_off;
wire [83:0] seq_notes, seq_vels;
wire [3:0]  song_sel;
wire        run, seq_restart, song_end;
wire [15:0] tick_pos;
wire [5:0]  beat_pos;
wire [83:0] key_notes;          // 键位表（可被 KEY 命令改）
wire        key_modified;

bt_top #(
    .CLK_HZ          (CLK_HZ),
    .BAUD            (115200),
    .BASE_NOTE       (60),
    .STATE_PERIOD_MS (500)
) u_bt (
    .clk(sys_clk), .rst_n(audio_rst_n), .sample_ce(sample_ce),
    .bt_rx(bt_rx), .bt_tx(bt_tx),

    // 本地按钮那一路：仍走原来的 song_control
    .ext_song_sel (song_sel_btn),
    .ext_auto_play(auto_play_btn),
    .ext_restart  (restart_btn),

    // 12 槽触摸键（octave_control 之后、note_merge 之前的那束）
    .ext_on   (key_on),
    .ext_off  (key_off),
    .ext_notes(key_notes_mapped),
    .ext_vels (key_velocities),

    .seq_gate(seq_gate), .seq_on(seq_on), .seq_off(seq_off),
    .seq_notes(seq_notes), .seq_vels(seq_vels),

    .song_sel(song_sel), .run(run), .tick_pos(tick_pos),
    .beat_pos(beat_pos), .song_end(song_end),

    .key_notes(key_notes), .key_table_modified(key_modified),

    .t_set(t_set), .t_val(t_val),
    .v_set(v_set), .v_val(v_val),
    .o_set(o_set), .o_val(o_val),
    .f_set(f_set), .f_val(f_val),
    .b_set(b_set), .b_val(b_val),
    .m_set(m_set), .m_val(m_val),
    .l_set(l_set), .l_val(l_val)
);
```

`note_merge` 那边的 `auto_play` 请接 **`run`**，不要再接 `song_control.auto_play`：

```verilog
note_merge u_merge (
    .auto_play(run),            // <- 这里
    .key_gate(...), .key_on(...), .key_notes(...), .key_velocities(...),
    .seq_gate(seq_gate), .seq_on(seq_on),
    .seq_notes(seq_notes), .seq_vels(seq_vels),
    ...
);
```

`o_set/o_val` 是八度偏移，`key_notes` 是键位表——这两路的优先级由你定：
手机改过键位表（`key_modified=1`）之后，`touch_note_mapper` 的固定映射要让它覆盖。

### 3.3 `sources.f`

按"将来搬进 `src/` 之后"的路径写，接好 `top.v` 后追加：

```
sequencer/sequencer_core.v
sequencer/song_rom.v
sequencer/note_map.v
bt/uart_rx.v
bt/bt_line_buf.v
bt/bt_cmd_parse.v
bt/bt_song_writer.v
bt/bt_song_ram.v
bt/bt_song_info.v
bt/bt_cmd_apply.v
bt/bt_key_table.v
bt/bt_note_monitor.v
bt/bt_status_snapshot.v
bt/bt_up_arb.v
bt/bt_uplink_fmt.v
bt/bt_tx_arb.v
bt/bt_top.v
```

**注意**：`wip/sequencer/sequencer_core.v` 和 `src/sequencer/sequencer_core.v` **是两个同名模块**，
综合文件表里只能出现一份。用 `wip/` 这份（它支持绝对音高 0–127，`src/` 那份注释里写死
只允许 60–71，蓝牙下载的曲子会超出这个范围）。

---

## 4. 上行消息

一行一条，`\n` 结尾，不带 `\r`（App 要容忍 `\r\n`）。数字一律十进制、无前导零。

| 板子发 | 什么时候 | 例 |
| --- | --- | --- |
| `PONG` | 收到 `PING` | `PONG` |
| `OK` | 普通命令成功 | `OK` |
| `RDY` | `SB` 接受，可以开始发事件 | `RDY` |
| `DONE,n` | `SE` 提交成功，n = 实际条数 | `DONE,185` |
| `ERR,c` | 命令失败，c 见下表 | `ERR,1` |
| `K,pitch,vel,ms` | 起音（音序器或人手的都报） | `K,60,20,1534` |
| `KO,pitch,ms` | 收音 | `KO,60,2810` |
| `KEYS,p0,…,p11` | `KEY?` 回读 | `KEYS,60,61,…,71` |
| `STATE,run,song,tick` | 每 500 ms 一行 | `STATE,1,8,144` |
| `VER,v2` | 收到 `VER`（协议外的小扩展） | `VER,v2` |

`ms` 是上电后的毫秒计数，24 位，约 4.6 小时回绕。

### 错误码（`bt_cmd_apply` 和 `bt_song_writer` 共用这一张表）

| c | 含义 | 典型触发 |
| --- | --- | --- |
| 1 | 数值越界 | `T,6`、`V,200`、`E` 里 `vel=0` |
| 2 | 参数个数 / 语法 / 不认识的命令 | `KEY,0`、`FOO` |
| 3 | 状态不对 | 没下载过就 `S,8` |
| 4 | 数量或长度不对 | `SE` 时条数和 `SB` 声明的不符；单行超过 64 字节 |
| 5 | 容量不够 / 发多了 | `SB` 声明超过 255 条；实际发的比声明的多 |
| 6 | 没有下载会话 | 没 `SB` 就发 `E` / `SE` |

---

## 5. 和 10 月初草案的差异（已回写进正本）

`bt_protocol.md` 已经按实际 RTL 改过一遍，第 3.2、4 节现在和这里一致，不用再对照着看。
这一节留的是**改动记录和理由**：为什么实现和 10 月初那版草案不一样，App 端容易踩哪几条。
以后再有对不上的地方，以本节为准。

### 5.1 下载命令换了形式

| 10 月初的草案 | 实际实现 |
| --- | --- |
| `SONG,fpt,count` | **`SB,count,fpt`**（两个参数顺序也反了） |
| `N,pitch,dur,vel`（起始时间板子自己累加） | **`E,start,dur,pitch,vel`**（起始 tick 由 App 算好） |
| `R,dur`（休止） | **不要了**：起始 tick 之间留空档就是休止 |
| `END` | **`SE`** |
| — | **`SA`**：中途放弃，回 `OK` |

为什么改：

- `E` 带绝对起始 tick，App 端做一次前缀和就行（`start[i] = start[i-1] + dur[i-1]`），
  换来的是——将来要做柱式和弦，同一个 `start` 发两条 `E` 就够了，协议一个字不用改。
  按正本那种"板子累加"的写法，天生只能单声部。
- `SB` 先声明条数，板子能提前回 `RDY`、能拒绝超发（`ERR,5`）、能在 `SE` 时校验条数
  （`ERR,4`）。正本的 `SONG` 虽然也有 `count`，但顺序是 `fpt,count`，容易记错。
- `SA` 是新增的：App 用户中途退出下载，总得有条命令告诉板子别等。

### 5.2 力度是 5 位（0–31），不是 0–127

下行 `E` 的 `vel` 取 1–31；上行 `K` 的 `vel` 也是 0–31。板内 12 槽总线上是 7 位，
存的是 `vel << 2`（和音序器、`velocity_bank` 的约定一致），蓝牙这层负责移回来。

### 5.3 下载失败**不保留**上一首

协议正本 §5.x 写的是"下载中收到 `X` 中止，**保留上一首**"。实际实现是单缓冲：
`SB` 一到就把 `dl_valid` 拉低、旧曲作废，`SE` 校验通过才重新置位。

理由：256 事件 × 36 位 = 9 Kb，双缓冲要多占一块 BSRAM，为"一次失败的下载"回滚不值得。
App 端失败重发一遍就行，反正就几 KB。

### 5.4 下载中不拒绝控制命令

`SB` 之后、`SE` 之前收到 `T`/`V`/`L`/`PING` 之类，板子**照常执行并回 `OK`**，
不打断下载。协议正本没写这一条，但反过来做的话，App 卡在一个长下载里就再也探测不到板子
是否还活着。唯一的例外是 `S,8`：下载没完成时回 `ERR,3`。

### 5.5 `X` 会顺带回到曲首

`X` 除了停表，还会打一拍 `restart`。协议正本只说"停止播放"，但音序器的 `run=0`
只是停走带，**正在响的音 `seq_gate` 还挂着**，不 `restart` 就一直嗡鸣。`restart` 会把
走带清回 0，不过 `S,n` 本来就总是从曲首开始，没有代价。

### 5.6 其它小条目

- `T,6`（测试音色）会对 App 拒绝，回 `ERR,1`；`T,7`（吉他）接受。和协议 §3.1 一致。
- 协议里没有循环命令，`bt_top` 里 `loop_en` 固定接 0。
- **起始 tick 必须 ≥ 1**：音序器在 `ev0_start == new_tick` 时起音，而 `new_tick`
  从 1 开始数，写 0 的那条永远不会响。内置曲目都用 48（一拍前奏）起步，App 也跟着这么做。
- 下载没有超时机制。安全来自"新的 `SB` 一律重置会话"，所以不管卡在哪，再发一个 `SB`
  就能救回来，不需要看门狗。

### 5.7 两条边界（2026-10-31 修）

- **一次最多声明 255 条事件，不是 256**。`expected`/`count`/`dl_events` 都是 8 位，
  收下 256 会截成 0——`SB` 回 `RDY`，第一条 `E` 反而报 `ERR,5`。现在 `SB,256` 直接拒绝。
- **参数超过 -32768~32767 回 `ERR,2`**，在解析层就挡住。以前是 16 位累加，`65536` 回绕成 0，
  `-65534` 截成 `+2`，都能穿过各命令的范围检查。

另外 **`KO` 先于同一拍的 `K` 发出**（换音重复触发时）。以前是反的，App 会看到
"新音刚按下就被松开"，录音里那条成了零时值。

---

## 6. 设计约定

### 6.1 上行仲裁

四个源按**消息**级仲裁，优先级从高到低：

| 序号 | 源 | 内容 |
| --- | --- | --- |
| 0 | `bt_cmd_apply` | `OK` / `PONG` / `ERR` / `KEYS` / `VER` |
| 1 | `bt_song_writer` | `RDY` / `DONE` / `ERR` |
| 2 | `bt_note_monitor` | `K` / `KO` |
| 3 | `bt_status_snapshot` | `STATE` |

各源用**电平** `req` 保持到 `ack`，不是单拍脉冲——组包器忙的时候脉冲会丢消息。
仲裁器选中一个源之后会一直服务到它 `done`，中途不会换人。

`K`/`KO` 排在应答后面是刻意的：手机最关心的是"命令成没成"，琴键动画晚几十毫秒无所谓。

### 6.2 琴键回显的两种收音

`bt_note_monitor` 盯着 `seq_on/seq_off`。但音序器 `restart` 时直接把 `seq_gate` 拉低，
**不产生 `seq_off` 脉冲**，所以 `bt_top` 里额外做了一路门限下降沿：

```verilog
wire [11:0] mon_off = seq_off | ext_off | gate_fall;
```

换曲、按停止都会让挂着的音报一个 `KO`，手机上不会留下一直亮着的键。

### 6.3 触摸键优先

同一个键上，音序器和手指撞在一起时，回显上报**手指**的音高和力度
（`ext_on[k]` 那一拍选 `ext_notes`），因为人手上的动作比回放更该被记下来。

### 6.4 上行带宽是瓶颈

115200 下一条 `K,60,20,1234\n` 约 1.1 ms。音序器最密时 20 ms 一个音（120 BPM、48 tick/拍
的一半），四声部一起也就 4.5 ms，够用。但**测试或极快的曲子**（一个 tick 一个音）会超，
`bt_note_monitor` 对每个键只有一个待发标志，同键两拍之内连击会合并掉前一次——
对动画来说看不出来，这是刻意的取舍，不为此堆 FIFO。

---

## 7. 待你确认

1. **下载命令形式**（§5.1）。App 还没写，现在改 RTL 的成本很低；如果你觉得
   `N,pitch,dur,vel` 那套"板子自己累加"更好用，我改 `bt_song_writer` 和它的 TB。
2. **`src/` 还是 `wip/` 的 `sequencer_core.v`**。两份同名模块，蓝牙下载必须用 `wip/` 那份
   （绝对音高）。`src/` 那份要不要一起换成 `wip/` 的？
3. **`t_set`/`v_set`/`f_set` 那七八个脉冲**目前没人接。`timbre_control`、`volume_control`、
   `effect_control_v2` 等模块要按协议 §3.1 的写法加 `ext_set`/`ext_value` 输入，
   然后在这里"最后动的赢"。这部分我没动 `src/`，等你来加。
4. **`bt_tx_arb` 的 s1 通道**现在接 0 空着。它原本是给字节级双路仲裁用的，
   后来仲裁挪到了消息级。留着是因为它已经测过，你要是觉得碍事我删掉。
5. **键位表覆盖**：`key_modified=1` 之后，`touch_note_mapper` 的固定映射要让
   `bt_top.key_notes` 覆盖。这条在 `top.v` 里由你决定接法。
6. **`STATE` 要不要带音色/音量**（可选）。现在只报 `run,song,tick`。App 自己发的值
   它自己记得住，只有本地按键/编码器改动会让两边不一致。要加的话 `bt_top` 得多接
   `timbre_sel` / `master_volume` 三个输入，随口一说，不着急。
