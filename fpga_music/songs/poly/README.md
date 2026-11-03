# 复杂曲曲谱（多声部）

这两份 JSON 是 `poly_sequencer` 的数据源，不是旧 `.song` 格式。改动流程：

```
py tools/polyjson2rom.py      # 重新生成 fpga_music/src/sequencer/poly_song_rom.v
```

生成文件请勿手改。改谱只改这里的 JSON，然后重跑脚本、重跑仿真核对：

```
cd fpga_music/sim
iverilog -g2005 -s tb_poly_sequencer -o tb_poly.vvp tb_poly_sequencer.v \
  ../src/sequencer/poly_sequencer.v ../src/sequencer/poly_song_rom.v
vvp tb_poly.vvp
cd ../..
py tools/check_poly_seq.py
```

## 曲目号对应

| 选曲号 | 文件 | 曲目 | 事件数 | 长度 | 速度 | 同时按住上限 |
|---|---|---|---|---|---|---|
| 4 | `turkish_march.json` | 土耳其进行曲（开头带左手伴奏选段） | 120 | 1920 tick / 20.0 s | 120 BPM | 4 |
| 5 | `exodus.json` | 出埃及记（la-re-la-sol 主体） | 180 | 2304 tick / 30.0 s | 96 BPM | 5 |

对应关系写死在 `tools/polyjson2rom.py` 的 `SONG_ORDER` 里，顺序就是 ROM 槽序，
不要靠文件名排序。

## 格式（schema = `fpga-poly-song-v1`）

每个事件四个有效字段：`start_tick`、`duration_ticks`、`midi`、`velocity`。

- 时间单位是四分音符的 1/48 拍，起点从 tick 0 算，结束 = `start_tick + duration_ticks`。
- 事件必须按 `start_tick` 升序排列，脚本会校验。
- `velocity` 是 1–127，不是旧 36 位 ROM 里的 5 位力度。
- 允许同一 `start_tick` 多个事件（和弦），允许同音高重复或重叠，
  也允许 `start_tick = 0`（旧播放器会漏掉 tick 0，新播放器不会）。
- `frames_per_tick` 是 48 kHz 下每 tick 的采样数，生成器直接写进 ROM 头。

## 槽位

槽位（0–11）由生成器**离线**分配：按起始 tick 顺序，给每个事件挑一个
"已经空出来的最小槽号"，结果写进 ROM 的 `[9:6]` 字段。所以 RTL 端没有
任何查找/仲裁，只看 ROM 里的槽号。旧音序器用 `note % 12` 当槽位，
C3/C4/C5 会抢同一个位置，和弦里跨八度同音名放不出来——这就是要换播放器的原因。

两首实测最多 4/5 个同时按住，12 个槽位余量充足。

## 来源与改动说明

- 土耳其进行曲：Mutopia 公开 MIDI 的起音后 20 秒，片尾按试听边界截断，
  不保证自然乐句结束。转成固定 120 BPM、48 PPQ 网格只是时间编码方式，
  不代表原谱速度就是 120；量化误差最多约 5.21 ms。
  来源：<https://www.mutopiaproject.org/ftp/MozartWA/KV331/KV331_3_RondoAllaTurca/>
- 出埃及记：按 EveryonePiano 9408 双手谱第 12–23 小节人工整理的改编，
  右手降一个八度，部分低音、持续音与衔接做了适应性改编，不是原录音逐音复刻。
  速度 96 BPM、48 PPQ；左手短音约 0.46 拍，量化后 22 tick。
  来源：<https://www.everyonepiano.cn/Music-9408.html>

两份都没有延音踏板、左右手分音色、动态音色切换的数据，不要对外宣称支持。
