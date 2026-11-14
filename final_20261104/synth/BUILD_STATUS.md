# 本次构建状态（跟弹模式：板上启动 + 屏幕接游戏）

> 自动生成，用于会话意外中断 / 换人接手时人工核对。
> 最后更新：2026-11-14 21:00（跟弹模式已放弃，见下方「最终结论」）

## 目标

新增板上入口（F19 长按 1.5 s）+ HDMI 跟弹页接游戏状态。
代码全部完成，仿真 47 项全过（`sim/tb_game_entry.v` 22 项、`sim/tb_hdmi_game_score.v` 25 项）。

## 最终结论（2026-11-14 21:00）

**跟弹模式放弃。两次布线尝试都失败，不再重试。**

| 尝试 | place_option | 耗时 | CLS | DSP | 未布通网络 |
|---|---|---|---|---|---|
| 第 1 次 | 3（官方默认） | 7 h 42 min | 62,815 / 69,120 = 91% | 295 / 298 = 99% | 2,651 |
| 第 2 次 | 4 | 1 h 05 min | 65,286 / 69,120 = 95% | 295 / 298 = 99% | 4,634 |

结论：
- **`place_option` 数字大不等于效果好**——4 比 3 摆得更挤（CLS 91%→95%），
  反而多了 1,983 条布不通的网络。这条路是死的，不要再用别的档位试。
- 真正的墙是 **DSP 295/298（99%）**。跟弹模式要多吃 11 个 DSP，
  摆进最后 3 个空位之后周边布线彻底堵死。
- 板子**完全没被碰过**：`impl/pnr/project.fs` 还是 11-13 21:28 那个
  已知可用版本，`synth/backup_build1/project_good_2291bae8.fs` MD5 校验一致。

## 板上现在跑的是什么

已知可用的 v1 固件（MD5 `2291bae8…`，11-13 21:28）：5 首内置曲目
（0 茉莉花 / 1 小星星 / 2 卡农 / 3 致爱丽丝 / 4 出埃及记）+ 测试模式
（T18+U21 长按 1.5 s）+ HDMI + LCD + 蓝牙 App。**没有跟弹模式，没有土耳其进行曲。**

## 遗留：土耳其进行曲（源码就绪，从未构建）

源码已改好并仿真通过（见本文件末尾「第二次构建」一节），但**一次都没综合过**，
所以没人知道它占多少资源。

它和跟弹模式不是一回事：跟弹模式贵在 DSP（+11 个），而土耳其进行曲只是多一个
12 槽音序器 + 加深 ROM，**基本不吃 DSP**。所以它有可能塞得进去，跟弹模式塞不进去。

想验证的话**先只跑综合**（约 1 小时），看 `impl/gwsynthesis/fpga_project_1_syn_rsc.xml`
里的 DSP 和 CLS：

- DSP ≥ 298 或 CLS > 92% → 直接放弃，别浪费几小时布线
- DSP ≤ 288 且 CLS ≤ 88% → 才值得跑一次 PnR

注意：综合会覆盖 `impl/gwsynthesis/project.vg`（现存的是跟弹模式那版网表），
而 `fpga_project_1.gprj` 现在**没有**列 `poly_sequencer.v` / `poly_song_rom.v`，
要跑综合得先把这两个文件加回去。

## 构建命令

```bash
cd /c/Users/gzgz5/projects/fpga_music/final_20261104
"C:/Gowin/Gowin_V1.9.12.04_x64/IDE/bin/gw_sh.exe" synth/build.tcl > synth/build.log 2>&1
```

## 烧录命令（已实测可用，2026-11-14 02:10 成功，耗时 24.6 s）

**必须用 Windows 绝对路径。** 相对路径会报
`Error: Not found any data File`——不是权限问题，是 Gowin CLI 不认 POSIX 相对路径。

```bash
"C:/Gowin/Gowin_V1.9.12.04_x64/Programmer/bin/programmer_cli.exe" \
  --device GW5AST-138B --operation_index 2 \
  --fsFile "C:\Users\gzgz5\projects\fpga_music\final_20261104\impl\pnr\project.fs"
```

`--operation_index 2` = SRAM Program。**只烧 SRAM，不写 Flash**，
断电后恢复原样，安全。

## 版本对照

| 版本 | MD5 | 大小 | 时间 | 说明 |
|---|---|---|---|---|
| 旧（已知可用） | `2291bae8612571d278f0319ca9e8ca87` | 42,129,408 | 11-13 21:28 | 测试模式那一版，无跟弹入口。**02:10 已重新烧过一遍，板上现在跑的就是它** |
| 新（本次） | 见下方「结果」 | — | — | 加跟弹模式 |

判断新版有没有出来：看 `impl/pnr/project.fs` 的修改时间。
**还是 `11-13 21:28` 就是还没出。**

## 综合结果（已完成）

| 项 | 本次 | 上次 | 变化 |
|---|---|---|---|
| Logic (LUT+ALU) | 110,804 / 138,240 | 110,651 | +153 |
| Register | 53,802 / 139,095 | — | — |
| BSRAM | 231 / 340 | 260 | 未涨 |
| DSP 类 | 214+26+34 | 289.5 | 未涨 |

16 份 `game_song_rom` 被折叠成常量表，没有真的例化 16 份 ROM。

## 结果

- [ ] 布线完成 —— **两次尝试均失败，已放弃**
- [ ] 时序 slack ≥ 0 —— 无新版本可测
- [x] 板上跑的是已知可用固件 `2291bae8…`（11-13 21:28，02:10 复烧验证过）

## 板上验证步骤

见 `src/features/README.md` 的「现场步骤」一节。要点：

1. 长按 F19（黑色2键）约 1.5 s 松开 → 屏幕切跟弹页，12 个音，第 1 个绿框，灯带 C 键黄
2. **按住 C 不放**，约 0.5 s 后自动判对，绿框跳到 D
3. 弹完 12 个音自动结束回演出页；中途长按 F19 可退出

---

# 换人接手须知（队友先到的话看这里）

> ⚠️ **2026-11-14 21:00 起本节已作废**：不再有构建在跑，跟弹模式已放弃。
> 现在板上就是能用的那一版，什么都**不需要**做。下面是历史记录，留着以防有人想重试。

## 绝对不要做的事

| 别做 | 为什么 |
|---|---|
| **关终端 / 关 VSCode / 关 Claude Code 窗口** | 布线进程是它的子进程，一关就全没了，2 小时白跑 |
| **给板子断电 / 拔 USB** | 电路板压在亚克力板下面，螺丝没拧紧，开关在亚克力底下，一旦断了很难再开 |
| **自己敲一条 gw_sh 命令重跑** | 会和正在跑的抢 CPU，两个都变慢 |
| **删 `impl/` 目录** | 那是唯一的中间结果 |

## 该做的（按顺序看）

### 1. 先看现在到哪了

```bash
cd /c/Users/gzgz5/projects/fpga_music/final_20261104
tail -5 synth/build.log
ls -la impl/pnr/project.fs
```

三种情况：

| `build.log` 最后几行 | 意思 | 怎么办 |
|---|---|---|
| `[60%] Routing Phase 0 completed` | 还在布线 | 等。看下面第 2 条判断死没死 |
| `Place & Route finish` / `Finished` | **布线完了** | 看第 3 条 |
| 一堆 `ERROR` / `Error:` | 失败了 | 什么都别动，把日志留着，等人来 |

### 2. 判断是不是真的卡死了

```powershell
Get-Process gw_sh | Select-Object Id,CPU,@{n='MB';e={[int]($_.WorkingSet64/1MB)}}
```

隔一分钟跑两次，看 `CPU` 那个数**有没有变大**：

- 变大 → 在干活，等着
- 一分钟一点都不变 → 可能真挂了，别自己杀，等人

（02:12 时是 8495 秒，一直在涨。）

### 3. 如果布线完了

```bash
grep -iE "slack|violation|Setup|Hold" impl/pnr/project.rpt.txt | head -40
```

- **Setup 和 Hold 都是 0 violation / slack ≥ 0** → 可以烧，用上面「烧录命令」那一节
- **有负 slack** → **别烧**，时序不过上板会乱跑，等人来

### 4. 如果屏幕上弹了个权限确认框

Claude Code 弹 `Do you want to proceed?` 之类的时候，会话就停在那里不动了。

- 按 `Enter` 或方向键选 `Yes` 再回车
- 如果是问 `allow always` 之类，选允许

### 5. 什么情况下什么都别做

**看不懂日志的时候，就什么都别做。** 板子不会自己坏，等原班人马来处理，
比乱试造成不可逆的状态强。

---

# 如果会话断了（原班人马看）

看 `synth/build.log` 最后几行：

- 停在 `[60%] Routing Phase 0 completed` → 布线没跑完，重跑上面的构建命令
- 出现 `GowinSynthesis finish` / `Place & Route finish` → 已完成，看 `impl/pnr/project.rpt.txt`
  里的 `Setup` / `Hold` 一节

## 后续计划（跟弹这版之后）

1. **出埃及记**：板上已经是 song 4（`autoplay_player.v` `EXODUS_SONG = 4'd4`），
   **FPGA 不用改**。只需要改 App 两行：`Protocol.kt:46` 的 `setOf(0,1,2,3,8)` 加 `4`，
   `MainActivity.kt:180` 的曲目列表加 `4 to "出埃及记"`。
2. **土耳其进行曲**：见下面「第二次构建」。源码已改好并仿真通过，只差一次构建。

---

# 第二次构建：土耳其进行曲（源码已就绪，未构建）

2026-11-14 02:35 完成。**当前 `src/` 里已经是加了土耳其进行曲的版本**，
而正在跑的构建用的是改动前的源码（综合早就跑完了，不受影响）。

## 改了什么

| 文件 | 改动 |
|---|---|
| `src/autoplay/poly_sequencer.v` | **新增**，从 `fpga_music/src/sequencer/` 原样复制 |
| `src/autoplay/poly_song_rom.v` | **新增**，同上（内含 `poly_song_rom` + `poly_song_info`，512×48 bit） |
| `src/autoplay/autoplay_player.v` | 加 `TURKISH_SONG = 4'd5`；按键循环上限从 4 改到 5；例化 `poly_sequencer`；把原来 exodus/legacy 两路 mux 扩成三路 |
| `src/top.v` | `.LAST_BUILTIN_SONG(4'd4)` → `(4'd5)` |
| `fpga_project_1.gprj` | 加两个新文件 |
| `sim/tb_turkish.v` | **新增**，土耳其进行曲测试台 |
| `sim/tb_exodus_reg.v` | **新增**，出埃及记 + 内置曲回归测试台 |

`poly_sequencer` 的 `song_sel` 固定接 `2'd0`，即 `poly_song_rom` 里的
`turkish_march.json`（120 事件，1920 tick，120 BPM，最多 4 音同时）。

## 仿真结果（全部通过）

```
土耳其进行曲  PASS  onsets=120  max_tick=1920  song_sel=5  playing=0
回归（新旧 autoplay_player.v 输出逐行 diff）:
  song 0 (茉莉花)      IDENTICAL  onsets=48
  song 1 (小星星)      IDENTICAL  onsets=42
  song 2 (卡农)        IDENTICAL  onsets=84
  song 3 (致爱丽丝)    IDENTICAL  onsets=66
  song 4 (出埃及记)    IDENTICAL  onsets=180
```

前 5 个起音与 JSON 完全吻合：tick 0→71、24→69、48→68、72→69、96→57+72。

重跑仿真：

```bash
cd /c/Users/gzgz5/projects/fpga_music/final_20261104
SRC="src/autoplay/autoplay_sequencer.v src/autoplay/autoplay_song_rom.v \
src/autoplay/autoplay_exodus_sequencer.v src/autoplay/autoplay_note_merge.v \
src/autoplay/autoplay_note_map.v src/controls/button_event.v src/audio/input_filter.v"
/c/iverilog/bin/iverilog -g2005 -o /tmp/t.vvp -s tb_turkish sim/tb_turkish.v \
  src/autoplay/autoplay_player.v src/autoplay/poly_sequencer.v src/autoplay/poly_song_rom.v $SRC
/c/iverilog/bin/vvp /tmp/t.vvp | tail -12
```

## 还没做的

- **没综合过**，不知道资源涨多少。Logic 已经用掉 110,804/138,240（80%），
  `poly_song_rom` 大概多吃 2 个 BSRAM（还剩 109 个），LUT 估计几百。
  **有可能超。** 构建前先看综合报告。
- **没布线过**，时序未知。
- App 侧还没加曲目（见上面「出埃及记」那两条，一并加 `5 to "土耳其进行曲"`）。

## 怎么回退到「只有跟弹模式」那一版

改动前的三个文件备份在 `synth/backup_build1/`：

```bash
cd /c/Users/gzgz5/projects/fpga_music/final_20261104
cp synth/backup_build1/autoplay_player.v src/autoplay/
cp synth/backup_build1/top.v src/
cp synth/backup_build1/fpga_project_1.gprj .
```

`poly_sequencer.v` / `poly_song_rom.v` 留着不用删（不在 .gprj 里就不参与综合）。

