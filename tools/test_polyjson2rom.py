#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""polyjson2rom 的边界与溢出自测。

    py tools/test_polyjson2rom.py

覆盖交接说明里点名的几条边界：
  - 槽位刚好 12 个同时按住可以，13 个必须报错；
  - 事件数 255 可以，256 必须报错；
  - 起点倒退、力度 0/128、时长 0、结束 tick 溢出必须报错；
  - tick 0 起音要正常分配槽位；
  - 分配结果可复现（同一份谱跑两次结果一样）；
  - pack 的字段不互相串位。

不生成文件，也不碰 src/，只调生成器里的纯函数。
"""

import json
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from polyjson2rom import (  # noqa: E402
    KEY_SLOTS, MAX_EVENTS, SongError, assign_slots, load_song, pack,
)


def make_song(events, fpt=500, length=None, bpm=120):
    if length is None:
        length = max((e["start_tick"] + e["duration_ticks"]) for e in events)
    return {
        "schema": "fpga-poly-song-v1",
        "title": "test",
        "bpm": bpm,
        "frames_per_tick": fpt,
        "length_ticks": length,
        "events": events,
    }


def ev(i, start, dur, midi, vel):
    return {"id": i, "start_tick": start, "duration_ticks": dur,
            "midi": midi, "velocity": vel}


def load(song, tmpdir, name="s.json"):
    path = Path(tmpdir) / name
    path.write_text(json.dumps(song), encoding="utf-8")
    return load_song(path)


failures = []


def check(name, fn):
    try:
        fn()
        print("  ok   %s" % name)
    except AssertionError as exc:
        failures.append(name)
        print("  FAIL %s：%s" % (name, exc))


def expect_error(name, fn, needle):
    try:
        fn()
    except SongError as exc:
        assert needle in str(exc), "报错信息不对：%s" % exc
        print("  ok   %s" % name)
    except AssertionError:
        raise
    else:
        failures.append(name)
        print("  FAIL %s：本该报错却通过了" % name)


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")

    with tempfile.TemporaryDirectory() as tmp:
        # ---- 槽位容量：12 刚好够，13 溢出 ----
        def twelve():
            evs = [ev(i, 0, 48, 60 + i, 100) for i in range(KEY_SLOTS)]
            packed = assign_slots(load(make_song(evs), tmp, "a.json"))
            assert len(packed) == KEY_SLOTS
            slots = sorted(p[4] for p in packed)
            assert slots == list(range(KEY_SLOTS)), "12 个音应该正好占满 12 个槽：%s" % slots
        check("12 个同时按住可以放下", twelve)

        def thirteen():
            evs = [ev(i, 0, 48, 60 + i, 100) for i in range(KEY_SLOTS + 1)]
            expect_error("13 个同时按住必须报槽位不足",
                         lambda: assign_slots(load(make_song(evs), tmp, "b.json")),
                         "槽位全被占")
        thirteen()

        # ---- 事件数上限 ----
        def max_events():
            evs = [ev(i, i, 1, 60, 100) for i in range(MAX_EVENTS)]
            song = load(make_song(evs), tmp, "c.json")
            assert len(song["events"]) == MAX_EVENTS
        check("%d 个事件可以载入" % MAX_EVENTS, max_events)

        def over_events():
            evs = [ev(i, i, 1, 60, 100) for i in range(MAX_EVENTS + 1)]
            expect_error("%d 个事件必须报超容量" % (MAX_EVENTS + 1),
                         lambda: load(make_song(evs), tmp, "d.json"),
                         "超过")
        over_events()

        # ---- 字段范围 ----
        expect_error("起点倒退必须报错",
                     lambda: load(make_song([ev(0, 10, 4, 60, 100),
                                             ev(1, 9, 4, 60, 100)]), tmp, "e.json"),
                     "倒退")
        expect_error("力度 0 必须报错",
                     lambda: load(make_song([ev(0, 0, 4, 60, 0)]), tmp, "f.json"),
                     "velocity")
        expect_error("力度 128 必须报错",
                     lambda: load(make_song([ev(0, 0, 4, 60, 128)]), tmp, "g.json"),
                     "velocity")
        expect_error("时长 0 必须报错",
                     lambda: load(make_song([ev(0, 0, 0, 60, 100)]), tmp, "h.json"),
                     "duration_ticks")
        expect_error("音高 128 必须报错",
                     lambda: load(make_song([ev(0, 0, 4, 128, 100)]), tmp, "i.json"),
                     "midi")
        expect_error("结束 tick 超出 16 位必须报错",
                     lambda: load(make_song([ev(0, 0xFFF0, 0x20, 60, 100)]), tmp, "j.json"),
                     "超出 16 位")
        expect_error("length_ticks 比最后一个音还短必须报错",
                     lambda: load(make_song([ev(0, 0, 48, 60, 100)], length=10), tmp, "k.json"),
                     "还短")
        expect_error("schema 不对必须报错",
                     lambda: load({"schema": "x", "events": [ev(0, 0, 4, 60, 100)],
                                   "frames_per_tick": 500, "length_ticks": 4}, tmp, "l.json"),
                     "schema")

        # ---- tick 0 ----
        def tick0():
            evs = [ev(0, 0, 48, 38, 72), ev(1, 0, 48, 50, 72), ev(2, 0, 48, 69, 105)]
            packed = assign_slots(load(make_song(evs), tmp, "m.json"))
            assert [p[0] for p in packed] == [0, 0, 0], "tick 0 的事件起点被改动了"
            assert len({p[4] for p in packed}) == 3, "tick 0 三个音必须在不同槽"
        check("tick 0 起音正常分配", tick0)

        # ---- 同音名跨八度 ----
        def octaves():
            evs = [ev(0, 0, 48, 48, 100),   # C3
                   ev(1, 0, 48, 60, 100),   # C4
                   ev(2, 0, 48, 72, 100)]   # C5
            packed = assign_slots(load(make_song(evs), tmp, "n.json"))
            assert len({p[4] for p in packed}) == 3, "C3/C4/C5 必须各占一个槽"
            assert {p[5] for p in packed} == {0}, "音名应该都是 0"
        check("C3/C4/C5 同音名跨八度共存", octaves)

        # ---- 可复现 ----
        def repeatable():
            evs = [ev(0, 0, 48, 60, 100), ev(1, 24, 48, 64, 100),
                   ev(2, 24, 48, 67, 100), ev(3, 72, 24, 60, 90)]
            song = load(make_song(evs), tmp, "o.json")
            assert assign_slots(song) == assign_slots(song), "两次分配结果不一致"
        check("槽位分配可复现", repeatable)

        # ---- 打包不串位 ----
        def packing():
            cases = [
                (0x0000, 0x01, 0x00, 0x01, 0x0, 0x0),
                (0xFFFE, 0xFF, 0x7F, 0x7F, 0xB, 0xB),
                (0x1234, 0x56, 0x37, 0x48, 0x5, 0x7),
            ]
            for start, dur, midi, vel, slot, pc in cases:
                word = pack((start, dur, midi, vel, slot, pc))
                got = ((word >> 32) & 0xFFFF, (word >> 24) & 0xFF,
                       (word >> 17) & 0x7F, (word >> 10) & 0x7F,
                       (word >> 6) & 0xF, (word >> 2) & 0xF)
                assert got == (start, dur, midi, vel, slot, pc), \
                    "字段串位：写入 %s 读回 %s" % ((start, dur, midi, vel, slot, pc), got)
                assert (word & 0x3) == 0, "保留位应该填 0"
        check("48 位事件字字段不串位", packing)

        # ---- 真实两首 ----
        def real():
            root = Path(__file__).resolve().parent.parent
            for name in ("turkish_march.json", "exodus.json"):
                song = load_song(root / "fpga_music" / "songs" / "poly" / name)
                packed = assign_slots(song)
                assert len(packed) == len(song["events"])
                busy = {}
                for start, dur, _m, _v, slot, _p in packed:
                    # 上一个音恰好在 start 这一拍收，允许同槽紧接重触发
                    assert busy.get(slot, -1) <= start, \
                        "%s 槽 %d 被重叠占用" % (name, slot)
                    busy[slot] = start + dur
        check("两首真实曲谱的槽位不重叠", real)

    print("POLYJSON2ROM_SELFTEST: " + ("PASS" if not failures else
                                       "FAIL (%d)" % len(failures)))
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
