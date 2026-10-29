#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 songs/*.song 渲染成 WAV，不开板子先听一遍自动演奏。

音色只是"听得清旋律"的近似（方波 + 几个奇次谐波 + 简易 ADSR），和板上
instrument_voice 的音色不一样；这里只用来核对**音高、节奏、移调**对不对。

用法（在仓库根目录）：
    py tools/song2wav.py               # 渲染全部，写到 fpga_music/sim/song_<序号>_<文件>.wav
    py tools/song2wav.py 3             # 只渲染第 3 首
    py tools/song2wav.py 3 out.wav     # 第 3 首写到指定文件

WAV 在 .gitignore 里（fpga_music/sim/*.wav），不会进仓库。
"""

import math
import sys
import wave
from array import array
from pathlib import Path

from song2rom import SONG_SLOTS, parse_song

SR = 48000
TABLE = 1024
HARMONICS = [(1, 1.0), (3, 0.30), (5, 0.15), (7, 0.08), (9, 0.05)]


def build_table():
    tab = []
    for i in range(TABLE):
        t = 2.0 * math.pi * i / TABLE
        tab.append(sum(a * math.sin(h * t) for h, a in HARMONICS))
    peak = max(abs(v) for v in tab)
    return [v / peak for v in tab]


def render(song, table):
    """返回 int16 单声道样本数组。"""
    fpt = song["frames_per_tick"]
    total = song["length_ticks"] * fpt
    buf = [0.0] * total

    for start_tick, dur_tick, midi, vel5 in song["events"]:
        freq = 440.0 * 2.0 ** ((midi - 69) / 12.0)
        inc = freq * TABLE / SR
        begin = start_tick * fpt
        n = min(dur_tick * fpt, total - begin)
        if n <= 0:
            continue
        amp = (vel5 * 4) / 127.0 * 0.55
        attack = min(int(0.005 * SR), n // 4)
        release = min(int(0.012 * SR), n // 4)
        body = n - attack - release
        phase = 0.0
        pos = begin
        for i in range(attack):                      # 起音
            buf[pos] += table[int(phase) & (TABLE - 1)] * amp * (i / attack)
            phase += inc
            pos += 1
        k = math.exp(-1.0 / (0.35 * SR))             # 保持段：慢速衰减到 0.55
        lvl = 1.0
        for _ in range(body):                        # 保持
            buf[pos] += table[int(phase) & (TABLE - 1)] * amp * lvl
            phase += inc
            pos += 1
            lvl = 0.55 + (lvl - 0.55) * k
        tail = lvl
        for i in range(release):                     # 收音
            buf[pos] += table[int(phase) & (TABLE - 1)] * amp * tail * (1 - i / release)
            phase += inc
            pos += 1

    # 整段首尾各 5 ms 淡入淡出，避免咔哒声
    fade = min(int(0.005 * SR), total // 2)
    for i in range(fade):
        g = i / fade
        buf[i] *= g
        buf[total - 1 - i] *= g

    out = array("h", bytes(2 * total))
    for i, v in enumerate(buf):
        s = int(v * 32767.0)
        out[i] = 32767 if s > 32767 else (-32768 if s < -32768 else s)
    return out


def write_wav(path, samples):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(samples.tobytes())


def main():
    root = Path(__file__).resolve().parent.parent
    song_dir = root / "fpga_music" / "songs"
    out_dir = root / "fpga_music" / "sim"

    args = [a for a in sys.argv[1:]]
    files = sorted(song_dir.glob("*.song"))
    if not files:
        sys.exit("没有找到 %s/*.song" % song_dir)
    if len(files) > SONG_SLOTS:
        sys.exit("曲子 %d 首，超过 ROM 的 %d 个槽位" % (len(files), SONG_SLOTS))

    if args and args[0].isdigit():
        idx = int(args[0])
        if not 0 <= idx < len(files):
            sys.exit("序号 %d 超出 0..%d" % (idx, len(files) - 1))
        picks = [(idx, files[idx])]
        custom = Path(args[1]) if len(args) > 1 else None
    else:
        picks = list(enumerate(files))
        custom = None

    table = build_table()
    for idx, path in picks:
        song = parse_song(path)
        samples = render(song, table)
        out = custom or (out_dir / ("song_%d_%s.wav" % (idx, path.stem)))
        write_wav(out, samples)
        print("  [%d] %-16s %5.1f s  ->  %s"
              % (idx, song["name"],
                 len(samples) / float(SR), out))


if __name__ == "__main__":
    main()
