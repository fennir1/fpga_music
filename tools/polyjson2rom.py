#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 songs/poly/*.json（schema=fpga-poly-song-v1）转成多声部 ROM。

    py tools/polyjson2rom.py
    py tools/polyjson2rom.py --check      # 只做校验和统计，不写文件

输出 fpga_music/src/sequencer/poly_song_rom.v，里面有两个模块：

    poly_song_rom   事件表，每首 256 个字，一个字 48 位
    poly_song_info  每首的事件数 / 每 tick 采样数 / 总长 tick

事件字（48 位）：
    [47:32] start_tick       起始 tick
    [31:24] duration_ticks   时长 tick
    [23:17] midi             绝对音高 0..127
    [16:10] velocity         1..127（7 位，不再截成 5 位）
    [ 9: 6] slot             槽位 0..11，由本脚本离线分配
    [ 5: 2] pitch_class      midi % 12，LED 音名可视化直接查，省一个取模
    [ 1: 0] 保留，填 0

槽位分配
--------
旧音序器用 note%12 当槽位，C3/C4/C5 会抢同一个位置，和弦里同音名跨八度
根本放不出来。这里改成"离线动态分配"：

    按起始 tick 顺序遍历事件，给每个事件挑一个当前已经空出来的槽位
    （slot_free_at[slot] <= start_tick 里编号最小的那个），然后把该槽位的
    空闲时间更新成这个事件的结束 tick。

这样同一时刻发声的音一定落在不同槽位；跨八度同音名也能同时响。
分配结果写进 ROM，RTL 端不需要任何查找/仲裁逻辑，只看 slot 字段。

为什么离线做而不是在板上动态分配：曲子是静态的，离线分配的结果可复现、
可核对，RTL 少一套状态机，出错时看生成文件就能定位。12 个槽位对上
两首曲子实测最多 5 个同时按住，余量充足。

生成文件请勿手改；改谱请改 songs/poly/*.json 后重跑本脚本。
"""

import argparse
import json
import sys
from pathlib import Path

TICKS_PER_QUARTER = 48
KEY_SLOTS = 12
MAX_EVENTS = 255          # 8 位事件计数与 8 位地址
PAD_START = 0xFFFF
WORD_BITS = 48

# ROM 内的槽序 = 内置曲目号 - 4。顺序固定，不要靠文件名排序：
#   槽 0 -> song_sel 4 -> 土耳其进行曲
#   槽 1 -> song_sel 5 -> 出埃及记
SONG_ORDER = ["turkish_march.json", "exodus.json"]
SONG_SLOTS = len(SONG_ORDER)


class SongError(Exception):
    pass


def load_song(path):
    with path.open(encoding="utf-8") as fp:
        data = json.load(fp)

    if data.get("schema") != "fpga-poly-song-v1":
        raise SongError("%s: schema 不是 fpga-poly-song-v1" % path.name)

    events = data["events"]
    if not events:
        raise SongError("%s: 没有事件" % path.name)
    if len(events) > MAX_EVENTS:
        raise SongError("%s: %d 个事件，超过 %d（ROM 每首 256 字）"
                        % (path.name, len(events), MAX_EVENTS))

    prev = -1
    for ev in events:
        start = ev["start_tick"]
        dur = ev["duration_ticks"]
        midi = ev["midi"]
        vel = ev["velocity"]
        if start < prev:
            raise SongError("%s: 事件 id=%s 的 start_tick 倒退，必须先按起点排序"
                            % (path.name, ev.get("id")))
        prev = start
        if not 0 <= start <= 0xFFFF:
            raise SongError("%s: id=%s start_tick=%d 超出 16 位"
                            % (path.name, ev.get("id"), start))
        if not 1 <= dur <= 0xFF:
            raise SongError("%s: id=%s duration_ticks=%d 超出 1..255"
                            % (path.name, ev.get("id"), dur))
        if not 0 <= midi <= 127:
            raise SongError("%s: id=%s midi=%d 超出 0..127"
                            % (path.name, ev.get("id"), midi))
        if not 1 <= vel <= 127:
            raise SongError("%s: id=%s velocity=%d 超出 1..127"
                            % (path.name, ev.get("id"), vel))
        if start + dur > 0xFFFE:
            raise SongError("%s: id=%s 结束 tick 超出 16 位"
                            % (path.name, ev.get("id")))

    fpt = int(data.get("frames_per_tick") or 0)
    if not 1 <= fpt <= 0xFFFF:
        raise SongError("%s: frames_per_tick=%r 不合理" % (path.name, fpt))

    length = int(data.get("length_ticks") or 0)
    end = max(ev["start_tick"] + ev["duration_ticks"] for ev in events)
    if length < end:
        raise SongError("%s: length_ticks=%d 比最后一个音的结束 tick %d 还短"
                        % (path.name, length, end))

    return {
        "file": path.name,
        "title": data.get("title", path.stem),
        "bpm": data.get("bpm"),
        "fpt": fpt,
        "length": length,
        "events": events,
        "source": data.get("source", ""),
    }


def assign_slots(song):
    """贪心分配槽位，返回 [(start, dur, midi, vel, slot, pc), ...]。"""
    free_at = [0] * KEY_SLOTS
    out = []
    for ev in song["events"]:
        start = ev["start_tick"]
        dur = ev["duration_ticks"]
        end = start + dur

        slot = None
        for s in range(KEY_SLOTS):
            if free_at[s] <= start:
                slot = s
                break
        if slot is None:
            busy = ", ".join("槽%d 占用到 %d" % (s, free_at[s])
                             for s in range(KEY_SLOTS))
            raise SongError("%s: tick %d 要起音，12 个槽位全被占（%s）"
                            % (song["file"], start, busy))

        free_at[slot] = end
        out.append((start, dur, ev["midi"], ev["velocity"],
                    slot, ev["midi"] % 12))
    return out


def pack(ev):
    start, dur, midi, vel, slot, pc = ev
    return ((start & 0xFFFF) << 32) | ((dur & 0xFF) << 24) | \
           ((midi & 0x7F) << 17) | ((vel & 0x7F) << 10) | \
           ((slot & 0xF) << 6) | ((pc & 0xF) << 2)


def stats(song, packed):
    """并发数、同 tick 起音数、同音名并发数——报告和核对都要用。"""
    events = song["events"]
    by_start = {}
    for e in events:
        by_start[e["start_tick"]] = by_start.get(e["start_tick"], 0) + 1
    max_same_tick = max(by_start.values())

    points = []
    for e in events:
        points.append((e["start_tick"], 1))
        points.append((e["start_tick"] + e["duration_ticks"], -1))
    points.sort()
    cur = peak = 0
    for _, d in points:
        cur += d
        peak = max(peak, cur)

    used = sorted({ev[4] for ev in packed})
    return {
        "max_same_tick": max_same_tick,
        "max_concurrent": peak,
        "slots_used": used,
        "end_tick": max(e["start_tick"] + e["duration_ticks"] for e in events),
    }


def emit(songs, out_path):
    lines = []
    w = lines.append
    w("`timescale 1ns/1ps")
    w("// ============================================================================")
    w("// 本文件由 tools/polyjson2rom.py 自动生成，请勿手改。")
    w("// 改谱请改 fpga_music/songs/poly/*.json 后重跑：py tools/polyjson2rom.py")
    w("//")
    w("// 事件字 48 位：[47:32] 起始 tick  [31:24] 时长  [23:17] 音高  [16:10] 力度")
    w("//               [9:6] 槽位  [5:2] 音名（midi 对 12 取余）  [1:0] 保留")
    w("// 槽位由生成器离线分配，保证同时发声的音不在同一个槽；跨八度同音名可同时响。")
    w("// ============================================================================")
    for idx, s in enumerate(songs):
        st = s["stats"]
        w("//   [%d] %-14s %3d 事件  %4d tick  %5.1f s  %s BPM"
          % (idx, s["file"], len(s["events"]), s["length"], s["seconds"], s["bpm"]))
        w("//        最多 %d 个同时按住，同 tick 最多 %d 个起音，用到槽 %s"
          % (st["max_concurrent"], st["max_same_tick"],
             ",".join(str(x) for x in st["slots_used"])))
        if s["source"]:
            w("//        来源 %s" % s["source"])
    w("// ============================================================================")
    w("module poly_song_rom (")
    w("    input  wire       clk,")
    w("    input  wire [1:0] song_sel,")
    w("    input  wire [7:0] addr,")
    w("    output reg  [%d:0] data" % (WORD_BITS - 1))
    w(");")
    w("    localparam integer DEPTH = %d;" % (SONG_SLOTS * (MAX_EVENTS + 1)))
    w("    reg [%d:0] mem [0:DEPTH-1];" % (WORD_BITS - 1))
    w("    integer i;")
    w("    initial begin")
    w("        for (i = 0; i < DEPTH; i = i + 1) mem[i] = %d'h%X;"
      % (WORD_BITS, (PAD_START << 32) | ((1 << 32) - 1)))
    for idx, s in enumerate(songs):
        w("        // ---- [%d] %s，%d 个事件 ----"
          % (idx, s["title"], len(s["events"])))
        for k, ev in enumerate(s["packed"]):
            w("        mem[%4d] = %d'h%012X;  // start=%4d dur=%3d midi=%3d vel=%3d slot=%2d pc=%2d"
              % (idx * (MAX_EVENTS + 1) + k, WORD_BITS, pack(ev),
                 ev[0], ev[1], ev[2], ev[3], ev[4], ev[5]))
    w("    end")
    w("    always @(posedge clk) data <= mem[{song_sel[0], addr}];")
    w("endmodule")
    w("")
    w("// ----------------------------------------------------------------------------")
    w("// 每首曲子的头部信息。song_sel 越界按第 0 首处理，事件数 0 表示空曲。")
    w("// ----------------------------------------------------------------------------")
    w("module poly_song_info (")
    w("    input  wire [1:0]  song_sel,")
    w("    output wire [7:0]  events,")
    w("    output wire [15:0] frames_per_tick,")
    w("    output wire [15:0] length_ticks")
    w(");")
    w("    // 连续赋值而不是 always @*：0 时刻也要有确定值，否则走带会卡在 X。")
    for name, field, width, default in (
            ("events", "n_events", 8, 0),
            ("frames_per_tick", "fpt", 16, 500),
            ("length_ticks", "length", 16, 0)):
        w("    assign %s =" % name)
        for idx, s in enumerate(songs):
            w("        (song_sel == 2'd%d) ? %d'd%d :" % (idx, width, s[field]))
        w("        %d'd%d;" % (width, default))
    w("endmodule")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    # Windows 控制台默认 GBK，直接 print 中文会乱码或抛 UnicodeEncodeError。
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")

    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="只校验和统计，不写文件")
    ap.add_argument("--out", default=None, help="输出路径，默认 src/sequencer/poly_song_rom.v")
    args = ap.parse_args()

    root = Path(__file__).resolve().parent.parent
    song_dir = root / "fpga_music" / "songs" / "poly"
    out_path = Path(args.out) if args.out else \
        root / "fpga_music" / "src" / "sequencer" / "poly_song_rom.v"

    files = [song_dir / name for name in SONG_ORDER if (song_dir / name).is_file()]
    if not files:
        sys.exit("没有找到 %s 里 SONG_ORDER 列出的曲谱" % song_dir)
    missing = [n for n in SONG_ORDER if not (song_dir / n).is_file()]
    if missing:
        sys.exit("缺少曲谱：%s" % ", ".join(missing))

    songs = []
    try:
        for path in files:
            song = load_song(path)
            packed = assign_slots(song)
            song["packed"] = packed
            song["stats"] = stats(song, packed)
            song["n_events"] = len(song["events"])
            song["seconds"] = song["length"] * 60.0 / (song["bpm"] * TICKS_PER_QUARTER)
            songs.append(song)
    except SongError as exc:
        sys.exit("校验失败：%s" % exc)

    print("输入目录 %s" % song_dir)
    for idx, s in enumerate(songs):
        st = s["stats"]
        print("  [%d] %-16s %3d 事件  %4d tick  %5.1f s  %s BPM  frames/tick=%d"
              % (idx, s["file"], len(s["events"]), s["length"],
                 s["seconds"], s["bpm"], s["fpt"]))
        print("      同时按住最多 %d，同 tick 起音最多 %d，槽位 %s，结束 tick %d"
              % (st["max_concurrent"], st["max_same_tick"],
                 st["slots_used"], st["end_tick"]))
        if st["max_concurrent"] > KEY_SLOTS:
            sys.exit("并发 %d 超过 %d 个槽位" % (st["max_concurrent"], KEY_SLOTS))

    if args.check:
        print("--check：未写文件")
        return

    emit(songs, out_path)
    print("生成 %s" % out_path)


if __name__ == "__main__":
    main()
