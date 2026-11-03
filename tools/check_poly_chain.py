#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""核对 tb_poly_playback_chain 的 dump：播放器 -> note_merge -> allocator 有没有丢事件。

    py tools/check_poly_chain.py

仿真先跑：
    cd fpga_music/sim
    iverilog -g2005 -s tb_poly_playback_chain -o tb_chain.vvp tb_poly_playback_chain.v \
      ../src/sequencer/poly_sequencer.v ../src/sequencer/poly_song_rom.v \
      ../src/sequencer/note_merge.v ../src/music_voice_allocator.v
    vvp tb_chain.vvp

记录文件 poly_chain_song0.txt / poly_chain_song1.txt 每行：
    TRIG <tick> <note> <vel>

只比对 (note, vel) 多重集，不比 tick：voice_trigger 比事件实际所在的 tick
晚几十拍（allocator 一批一批串行处理），那是设计内的延迟，不是错误。
tick 的精确性由 tb_poly_sequencer + check_poly_seq.py 负责。
"""

import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from polyjson2rom import assign_slots, load_song, SongError  # noqa: E402


def read_dump(path):
    trigs = []
    with path.open(encoding="utf-8") as fp:
        for lineno, line in enumerate(fp, 1):
            f = line.split()
            if not f:
                continue
            if f[0] == "TRIG" and len(f) == 4:
                trigs.append((int(f[2]), int(f[3])))
            else:
                raise SystemExit("%s:%d 无法解析：%s" % (path, lineno, line.rstrip()))
    return trigs


def check_song(name, json_path, dump_path):
    song = load_song(json_path)
    expected = assign_slots(song)

    trigs = read_dump(dump_path)
    problems = []

    want = Counter((ev[2], ev[3]) for ev in expected)
    got = Counter(trigs)
    for key, cnt in (want - got).items():
        problems.append("丢了起音 note=%d vel=%d ×%d" % (key[0], key[1], cnt))
    for key, cnt in (got - want).items():
        problems.append("多出起音 note=%d vel=%d ×%d" % (key[0], key[1], cnt))

    status = "PASS" if not problems else "FAIL"
    print("[%s] %s：期望 %d 个起音，allocator 收到 %d 个"
          % (status, name, len(expected), len(trigs)))
    for p in problems[:20]:
        print("    - " + p)
    if len(problems) > 20:
        print("    ... 还有 %d 条" % (len(problems) - 20))
    return not problems


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")

    root = Path(__file__).resolve().parent.parent
    sim = root / "fpga_music" / "sim"
    song_dir = root / "fpga_music" / "songs" / "poly"

    pairs = [
        ("土耳其进行曲", song_dir / "turkish_march.json", sim / "poly_chain_song0.txt"),
        ("出埃及记", song_dir / "exodus.json", sim / "poly_chain_song1.txt"),
    ]

    ok = True
    for name, json_path, dump_path in pairs:
        if not dump_path.is_file():
            print("[SKIP] %s：没有 %s，先跑仿真" % (name, dump_path.name))
            ok = False
            continue
        try:
            ok = check_song(name, json_path, dump_path) and ok
        except SongError as exc:
            print("[FAIL] %s：%s" % (name, exc))
            ok = False

    print("POLY_CHAIN_CHECK: " + ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
