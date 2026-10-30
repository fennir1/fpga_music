#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 songs/ 下的曲子渲染成一条连续的试听 WAV，方便一次听完再发给别人。

和 song2wav.py 用同一套渲染（方波 + 奇次谐波 + 简易 ADSR），只是把各首串起来，
中间留一段静音，听起来像一张小样带。

用法（在仓库根目录）：
    py tools/song_preview.py                  # 全部，写到 fpga_music/sim/all_songs_preview.wav
    py tools/song_preview.py out.wav          # 指定输出文件
    py tools/song_preview.py out.wav 1.2      # 曲间静音 1.2 s（默认 0.8 s）

注意：这是"听得清旋律"的近似音色，和板上的 instrument_voice 不一样，
只用来核对音高、节奏和整体顺序。
"""

import sys
from array import array
from pathlib import Path

from song2rom import SONG_SLOTS, parse_song
from song2wav import SR, build_table, render, write_wav


def main():
    root = Path(__file__).resolve().parent.parent
    song_dir = root / "fpga_music" / "songs"
    out = root / "fpga_music" / "sim" / "all_songs_preview.wav"
    gap = 0.8

    args = [a for a in sys.argv[1:]]
    if args and not args[0].isdigit():
        out = Path(args[0])
        args = args[1:]
    if args:
        gap = float(args[0])

    files = sorted(song_dir.glob("*.song"))
    if not files:
        sys.exit("没有找到 %s/*.song" % song_dir)
    if len(files) > SONG_SLOTS:
        sys.exit("曲子 %d 首，超过 ROM 的 %d 个槽位" % (len(files), SONG_SLOTS))

    table = build_table()
    silence = array("h", bytes(2 * int(gap * SR)))

    # 曲间静音 + 曲尾多留一点，整条首尾各淡入淡出 5 ms 由 render() 负责
    buf = array("h")
    total = 0.0
    for idx, path in enumerate(files):
        song = parse_song(path)
        samples = render(song, table)
        if idx:
            buf.extend(silence)
            total += gap
        buf.extend(samples)
        total += len(samples) / float(SR)
        print("  [%d] %-18s %5.1f s  %3d 事件" % (idx, song["name"],
                                                  len(samples) / float(SR),
                                                  len(song["events"])))
    buf.extend(silence)

    write_wav(out, buf)
    print("  -> %s  共 %.1f s" % (out, total + gap))


if __name__ == "__main__":
    main()
