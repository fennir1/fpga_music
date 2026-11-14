# 跟弹模式（Guide / Follow-along Mode）

现场演示用：屏幕上出一首练习曲的五线谱，灯带点亮当前该按的那个键，
**弹对才往下走，弹错不动**。不需要手机 App。

## 文件

| 文件 | 作用 |
|---|---|
| `game_key_entry.v` | 入口：F19 长按 1.5 s 翻转一次 |
| `game_core.v` | 判定器（原有，未改）：等弹对 / 节奏窗口两种模式 |
| `game_song_rom.v` | 3 首内置练习曲（原有，未改） |
| `game_song_bank.v` | 内置曲 + 下载曲的选择与校验（原有，未改） |
| `feature_hub.v` | 新增 `local_game_start/local_game_stop` 入口和 6 根只读进度线 |
| `../hdmi/hdmi_game_score.v` | 新增：把游戏状态打包成 HDMI 跟弹页的 688 位快照 |
| `../hdmi/hdmi_view.v` | 新增 `force_guide`：游戏期间锁在跟弹页 |
| `../top.v` | 接线、八度强制归零、HDMI 状态二选一 |

## 进入 / 退出

**长按 F19（黑色2键）约 1.5 s。**

- 这个键原本只负责切 HDMI 的演出/跟弹两页，不参与演奏，长按不会改音色、
  八度、力度或效果器，误触的代价只是翻一次页。
- 游戏没在跑 → 这一下是**开始**；游戏在跑 → 这一下是**停止**。
- 继续按住不会重复翻转，必须松开再按。
- 测试模式中长按无效（`entry_enable = !test_mode`）。
- App 手机琴键/鼓垫模式下长按无效（`performance_mode != 0` 时 hub 不接收）。
- 蓝牙路径不受影响：App 仍可用 `XG,s,m` 启动、`XS` 停止。

## 板上入口固定用哪一首

第 **0** 首 Do-Re-Mi（12 个音，MIDI 60..69，120 BPM），模式 0「等弹对才推进」。
要换曲子改 `feature_hub.v` 里 `local_game_start` 分支的 `game_song<=2'd0`。

## 屏幕

游戏一启动，HDMI 自动切到跟弹页并**锁住**，F19 短按翻不回去；游戏结束自动回到
自动演奏那一页。

| 画面元素 | 来自 |
|---|---|
| 五线谱上的音符 | 整首曲子（最多 16 个音）一次铺满两行 |
| 绿色高亮 + 绿框 | 当前该弹的音（`cursor = game_index`） |
| 底部 12 个键槽里发亮的那一格 | 当前目标实体键（`guide_mask`） |
| 右上角小方块 | 拍内位置，`guide_beat < 8` 时亮 |
| 右下 BPM | 由 `fpt` 推：500 → 120，600 → 100 |

弹对之后绿色框会跳到下一个音，这就是判定反馈。**没有显示对/错/漏的计数**。

## 灯带

游戏期间目标键为**黄色**（自动演奏是蓝色，手按是绿色）。
`music_note_strip` 里原本就有 `game_mode` 这个口子，这次没改它。

## 为什么必须把八度强制归零

内置曲的音高是绝对 MIDI 60..69，`game_core` 拿它跟**有效键表**
（`octave_key_notes`，含八度偏移）比。八度一旦非 0，键表整体平移，
一个都匹配不上，`game_core` 会立刻报 `fault=2` 并退出。

所以 `top.v` 里：

```verilog
wire game_octave_force = bt_game_running | game_local_start;
...
.ext_set(bt_o_set | test_octave_disable | game_octave_force),
.ext_value((test_octave_disable | game_octave_force) ? 4'sd0 : bt_o_value),
```

`bt_game_running` 是电平，覆盖整个游戏过程；`game_local_start` 是按下那一拍，
覆盖 `bt_game_running` 还没拉高的第一个判定周期。
`octave_control` 的 `ext_set` 是电平有效的装载使能，持续为 1 就一直锁在 0，安全。

## 现场步骤

1. 正常上电，弹几下确认声音正常。
2. 长按 F19 约 1.5 s，松开。
3. 屏幕切到「跟弹模式」，五线谱上出 12 个音，第 1 个标绿，
   灯带 C 键（键 0）变黄。
4. **按 C 键按住不放**，约 0.5 秒后自动判为弹对。
   第 1 个目标在 tick 48（`fpt=500`，500 个采样点 = 10.4 ms 一拍，
   48 拍 = 0.5 s）。提前按住也没关系：`game_core` 在目标到点时
   才判定，按住的那个键会被算作命中，不需要卡时间点。
   按早了又松开了也不会中断，只是记一次错（不显示）。
5. 弹对 → 绿框跳到第 2 个音（D），灯带 D 键变黄。
6. 弹错键 → 什么都不动。
7. 弹完 12 个音自动结束，屏幕回演出页。
8. 中途想退出：再长按 F19 约 1.5 s。

## 已知限制

1. **自定义曲（App 的 `XG,3,...`）在屏幕上只有当前一个音。**
   曲谱在 `game_song_bank` 的 RAM 里，没有第二读口，铺不出整首。
   内置曲 0..2 不受影响。
2. **屏幕跟弹页原本只认小星星**（`hdmi_twinkle_score.v` 的 42 个事件是常量，
   且 `autoplay_song == 1` 才出内容）。这次没有改它，只在游戏运行时把画面
   换成 `hdmi_game_score` 的输出。自动演奏那条路的显示行为保持不变。
3. **不显示对/错/漏次数。** `game_hit/wrong/miss` 在 `bt_app_link` 里仍然悬空。
   要在屏幕上显示得改 `dual_view_render` 的布局，或者放到 LCD 上。
4. **第一拍有 0.5 秒前奏。** 这是 `game_song_rom` 的 `start_tick = 48 + index*48`
   决定的，四首内置曲都是这样，不是 bug。**每弹对一个音，下一个音也要再等
   0.5 秒才到点**——节奏是 120 BPM 一拍一个音，不是连续往下掉。

## 内置曲目一览

| 编号 | 曲目 | 怎么选 |
|---|---|---|
| 0 | 茉莉花 | 短按选曲键 |
| 1 | 小星星 | 短按 2 次 |
| 2 | 卡农 | 短按 3 次 |
| 3 | 致爱丽丝 | 短按 4 次 |
| 4 | 出埃及记 | 短按 5 次 |
| 5 | 土耳其进行曲 | 短按 6 次 |

短按 = 选下一首，循环 0→1→…→5→0。长按 1.5 s = 播放/停止。
App 端也可以直接选曲（`S,编号`）。

**注意：** 5 号土耳其进行曲只有烧了「第二次构建」的固件才有。
烧之前板子上 `LAST_BUILTIN_SONG=4`，发 `S,5` 会被拒绝。
5. 板上入口只能用第 0 首、模式 0；换曲/换模式仍然要 App。

## 仿真

```bash
# 入口 + 判定链：长按只翻一次、启动第 0 首、弹对推进、弹错不推进、停止、测试模式拦截
iverilog -g2005 -o /tmp/tb_ge.vvp sim/tb_game_entry.v \
    src/features/game_key_entry.v src/features/feature_hub.v \
    src/features/game_core.v src/features/game_song_bank.v \
    src/features/game_song_rom.v src/features/feature_report.v
vvp /tmp/tb_ge.vvp

# 屏幕打包：3 首内置曲的音符/起点/时值、光标、BPM、自定义曲单音
iverilog -g2005 -o /tmp/tb_score.vvp sim/tb_hdmi_game_score.v \
    src/hdmi/hdmi_game_score.v src/features/game_song_rom.v
vvp /tmp/tb_score.vvp
```

`tb_game_entry` 覆盖 22 项，`tb_hdmi_game_score` 覆盖 25 项，全部 PASS。
