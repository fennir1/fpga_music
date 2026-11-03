#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 tb_poly_sequencer 的仿真记录和 songs/poly/*.json 逐事件比对。

    py tools/check_poly_seq.py

仿真先跑：
    cd fpga_music/sim
    iverilog -g2005 -s tb_poly_sequencer -o tb_poly.vvp tb_poly_sequencer.v \
      ../src/sequencer/poly_sequencer.v ../src/sequencer/poly_song_rom.v
    vvp tb_poly.vvp

记录文件 poly_seq_song0.txt / poly_seq_song1.txt 每行：
    ON  <tick> <slot> <note> <vel>
    OFF <tick> <slot>

核对三件事：
  1. 每个事件都恰好起音一次（按 起点/音高/力度 多重集比对）；
  2. 每个起音后面都有对应槽位的收音，且收音 tick == 起点 + 时长；
  3. 槽位分配和生成器离线算的一致（防止 ROM 和 RTL 对字段理解不同）。
"""

import sys
from collections import Counter, defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from polyjson2rom import assign_slots, load_song, SongError  # noqa: E402


def read_dump(path):
    ons = []
    offs = []
    with path.open(encoding="utf-8") as fp:
        for lineno, line in enumerate(fp, 1):
            f = line.split()
            if not f:
                continue
            if f[0] == "ON" and len(f) == 5:
                ons.append((int(f[1]), int(f[2]), int(f[3]), int(f[4])))
            elif f[0] == "OFF" and len(f) == 3:
                offs.append((int(f[1]), int(f[2])))
            else:
                raise SystemExit("%s:%d 无法解析：%s" % (path, lineno, line.rstrip()))
    return ons, offs


def check_song(name, json_path, dump_path):
    song = load_song(json_path)
    expected = assign_slots(song)

    ons, offs = read_dump(dump_path)
    problems = []

    # 1) 起音多重集
    want = Counter((ev[0], ev[2], ev[3]) for ev in expected)
    got = Counter((t, n, v) for t, _s, n, v in ons)
    for key, cnt in (want - got).items():
        problems.append("缺起音 tick=%d note=%d vel=%d ×%d" % (key[0], key[1], key[2], cnt))
    for key, cnt in (got - want).items():
        problems.append("多出起音 tick=%d note=%d vel=%d ×%d" % (key[0], key[1], key[2], cnt))

    # 2) 槽位分配必须和生成器一致
    want_slot = Counter((ev[0], ev[4]) for ev in expected)
    got_slot = Counter((t, s) for t, s, _n, _v in ons)
    for key, cnt in (want_slot - got_slot).items():
        problems.append("槽位不符 tick=%d 期望槽%d ×%d" % (key[0], key[1], cnt))
    for key, cnt in (got_slot - want_slot).items():
        problems.append("槽位不符 tick=%d 仿真槽%d ×%d" % (key[0], key[1], cnt))

    # 3) 每个起音的收音 tick 必须等于 起点+时长
    #    按 (tick, slot) 配对：同一槽位同一 tick 只可能有一个事件
    off_by = defaultdict(list)
    for t, s in offs:
        off_by[s].append(t)
    for s in off_by:
        off_by[s].sort()

    for start, dur, _midi, _vel, slot, _pc in expected:
        end = start + dur
        if end not in off_by.get(slot, []):
            problems.append("槽%d 的收音 tick 不对：tick %d 起的音应在 %d 收"
                            % (slot, start, end))

    # 4) 槽位不能在同一时刻被两个音占用
    busy = defaultdict(list)
    for start, dur, _m, _v, slot, _p in expected:
        busy[slot].append((start, start + dur))
    for slot, spans in busy.items():
        spans.sort()
        for a, b in zip(spans, spans[1:]):
            if b[0] < a[1]:
                problems.append("槽%d 被重叠占用：%s 和 %s" % (slot, a, b))

    status = "PASS" if not problems else "FAIL"
    print("[%s] %s：期望 %d 个事件，仿真 %d 次起音 / %d 次收音"
          % (status, name, len(expected), len(ons), len(offs)))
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
        ("土耳其进行曲", song_dir / "turkish_march.json", sim / "poly_seq_song0.txt"),
        ("出埃及记", song_dir / "exodus.json", sim / "poly_seq_song1.txt"),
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

    print("POLY_SEQ_CHECK: " + ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
