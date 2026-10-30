#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 songs/*.song 文本谱转换成 fpga_music/wip/sequencer/song_rom.v。

注意输出目录：音序器这一套还没并入 src/，队友把 src/ 留给"确定好的代码"，
所以生成物先落在 fpga_music/wip/。等这一套定下来、整体搬进 src/sequencer/ 之后，
把下面的 out_path 改回 src 即可。

输入格式（UTF-8，每个音一行）：
    # name: 小星星          <- 曲名，写进生成文件头
    # bpm: 120             <- 速度，只影响 frames_per_tick
    # transpose: -5        <- 可选，整首移调多少半音（谱面按原调写）
    C4 1                   <- 音名 + 拍数（0.5 表示八分音符）
    R 1                    <- 休止
    A4 1 112               <- 可选的第三个字段是力度 1..127，缺省 100

输出内容：
    song_rom   事件表，每首曲子占 256 个字，一个字 36 位：
               [35:20] 起始 tick  [19:12] 时长 tick  [11:5] 音高  [4:0] 力度(5 位)
    song_info  每首曲子的事件数 / 每 tick 的采样数 / 总长 tick

约定：
    - 1 tick = 1/48 拍，120 BPM 时约 10.4 ms；
    - 所有曲子从 1 拍的前奏（48 tick）之后开始，给 LED 指引留反应时间；
    - 音高是绝对 MIDI（0..127），不限于 12 键音域：音序器取 note%12 当槽号
      （灯只表示音名），八度写进 next_octave/cur_octave 给 LCD 提示。落在
      BASE_NOTE..BASE_NOTE+11 之外的音会打印警告，方便核对谱面；
    - 单声部：音与音首尾相接，前一个音结束后才开始下一个；
    - 每首最多 256 个事件。
"""

import re
import sys
from pathlib import Path

TICKS_PER_BEAT = 48
LEAD_IN_TICKS = 48          # 曲首留 1 拍
BASE_NOTE = 60              # C4，与 top.v 的 BASE_NOTE 一致
KEY_COUNT = 12
DEFAULT_VELOCITY = 100
MAX_EVENTS = 256
SONG_SLOTS = 4              # 一个 ROM 固定放 4 首
DEPTH = SONG_SLOTS * MAX_EVENTS

SEMITONES = {
    "C": 0, "C#": 1, "DB": 1, "D": 2, "D#": 3, "EB": 3,
    "E": 4, "F": 5, "F#": 6, "GB": 6, "G": 7, "G#": 8,
    "AB": 8, "A": 9, "A#": 10, "BB": 10, "B": 11,
}
NOTE_RE = re.compile(r"^([A-Ga-g])([#bB]?)(-?\d+)$")


def note_to_midi(text):
    """'C4' -> 60，'F#3' -> 54。"""
    m = NOTE_RE.match(text)
    if not m:
        raise ValueError("音名无法解析: %s" % text)
    letter, accidental, octave = m.group(1).upper(), m.group(2), int(m.group(3))
    acc = ""
    if accidental == "#":
        acc = "#"
    elif accidental in ("b", "B"):
        acc = "B"
    pc = SEMITONES.get(letter + acc)
    if pc is None:
        raise ValueError("音名无法解析: %s" % text)
    return (octave + 1) * 12 + pc


def parse_song(path):
    name = path.stem
    bpm = 120
    transpose = 0
    events = []
    off_range = []
    tick = LEAD_IN_TICKS
    for lineno, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line:
            continue
        if line.startswith("#"):
            body = line[1:].strip()
            if body.lower().startswith("name:"):
                name = body.split(":", 1)[1].strip()
            elif body.lower().startswith("bpm:"):
                bpm = float(body.split(":", 1)[1].strip())
            elif body.lower().startswith("transpose:"):
                transpose = int(body.split(":", 1)[1].strip())
                if not -24 <= transpose <= 24:
                    raise ValueError("%s:%d 移调 %d 半音超出 -24..24"
                                     % (path, lineno, transpose))
            continue

        fields = line.split()
        if len(fields) not in (2, 3):
            raise ValueError("%s:%d 需要 2 或 3 个字段: %s" % (path, lineno, line))
        pitches, beats = fields[0], float(fields[1])
        velocity = int(fields[2]) if len(fields) == 3 else DEFAULT_VELOCITY

        dur_ticks = int(round(beats * TICKS_PER_BEAT))
        if not 1 <= dur_ticks <= 255:
            raise ValueError("%s:%d 时长 %g 拍换算成 %d tick，超出 1..255"
                             % (path, lineno, beats, dur_ticks))
        if not 1 <= velocity <= 127:
            raise ValueError("%s:%d 力度 %d 超出 1..127" % (path, lineno, velocity))

        if pitches.upper() != "R":
            midi = note_to_midi(pitches) + transpose
            if not 0 <= midi <= 127:
                raise ValueError(
                    "%s:%d 音高 %s (%d%s) 超出 MIDI 0..127"
                    % (path, lineno, pitches, midi,
                       "" if transpose == 0 else "，移调 %+d" % transpose))
            if not BASE_NOTE <= midi < BASE_NOTE + KEY_COUNT:
                off_range.append((lineno, pitches, midi))
            vel5 = max(1, min(31, (velocity + 2) // 4))
            events.append((tick, dur_ticks, midi, vel5))

        tick += dur_ticks

    if not events:
        raise ValueError("%s 里没有音符" % path)
    if len(events) > MAX_EVENTS:
        raise ValueError("%s 有 %d 个事件，超过 %d" % (path, len(events), MAX_EVENTS))
    if tick > 0xFFFF:
        raise ValueError("%s 总长 %d tick 超过 16 位" % (path, tick))

    frames_per_tick = int(round(48000 * 60.0 / (bpm * TICKS_PER_BEAT)))
    if not 1 <= frames_per_tick <= 0xFFFF:
        raise ValueError("%s 的 bpm %g 换算出的 frames_per_tick=%d 不合理"
                         % (path, bpm, frames_per_tick))
    return {
        "file": path.name, "name": name, "bpm": bpm, "transpose": transpose,
        "events": events, "length_ticks": tick,
        "frames_per_tick": frames_per_tick, "off_range": off_range,
    }


def pack(event):
    start, dur, note, vel = event
    return (start << 20) | (dur << 12) | (note << 5) | vel


def emit(songs, out_path):
    lines = []
    w = lines.append
    w("`timescale 1ns/1ps")
    w("// ============================================================================")
    w("// 本文件由 tools/song2rom.py 自动生成，请勿手改；改谱请改 songs/*.song。")
    w("// 事件字 36 位：[35:20] 起始 tick  [19:12] 时长 tick  [11:5] 音高  [4:0] 力度")
    w("// 音高是绝对 MIDI（0..127）：音序器取 note%12 作 12 键槽号，")
    w("// LED 按音名点灯，八度另走 next_octave/cur_octave 给 LCD 提示。")
    w("// 1 tick = 1/48 拍；每首曲子占 256 个字，最多 %d 首。" % SONG_SLOTS)
    w("//")
    for idx, s in enumerate(songs):
        w("//   [%d] %-12s %-16s %2d 事件, %4d tick, %.1f s, %.0f BPM%s"
          % (idx, s["file"], s["name"], len(s["events"]), s["length_ticks"],
             s["length_ticks"] * 60.0 / (s["bpm"] * TICKS_PER_BEAT), s["bpm"],
             "" if s["transpose"] == 0 else ", 移调 %+d" % s["transpose"]))
    w("// ============================================================================")
    w("module song_rom (")
    w("    input  wire       clk,")
    w("    input  wire [3:0] song_sel,")
    w("    input  wire [7:0] addr,")
    w("    output reg  [35:0] data")
    w(");")
    w("    localparam integer DEPTH = %d;" % DEPTH)
    w("    reg [35:0] mem [0:DEPTH-1];")
    w("    integer i;")
    w("    initial begin")
    w("        for (i = 0; i < DEPTH; i = i + 1) mem[i] = 36'hFFFFFFFFF;  // 填充：起始 tick 0xFFFF")
    for idx, s in enumerate(songs):
        w("        // ---- [%d] %s，%d 个事件 ----" % (idx, s["name"], len(s["events"])))
        for k, ev in enumerate(s["events"]):
            w("        mem[%4d] = 36'h%09X;  // start=%5d dur=%3d note=%3d vel=%2d"
              % (idx * MAX_EVENTS + k, pack(ev), ev[0], ev[1], ev[2], ev[3]))
    w("    end")
    w("    always @(posedge clk) data <= mem[{song_sel[1:0], addr}];")
    w("endmodule")
    w("")
    w("// ----------------------------------------------------------------------------")
    w("// 每首曲子的头部信息。song_sel 越界时按第 0 首处理，事件数为 0 表示无曲。")
    w("// ----------------------------------------------------------------------------")
    w("module song_info (")
    w("    input  wire [3:0]  song_sel,")
    w("    output wire [7:0]  events,")
    w("    output wire [15:0] frames_per_tick,")
    w("    output wire [15:0] length_ticks")
    w(");")
    w("    // 用连续赋值而不是 always @*：部分仿真器在 0 时刻不触发 always @*，")
    w("    // 会让 frames_per_tick 停在 X，走带直接卡死。连续赋值一定会求值。")
    w("    wire [1:0] sel = song_sel[1:0];")
    w("    assign events =")
    for idx, s in enumerate(songs):
        w("        (sel == 2'd%d) ? 8'd%3d :" % (idx, len(s["events"])))
    w("        8'd0;")
    w("    assign frames_per_tick =")
    for idx, s in enumerate(songs):
        w("        (sel == 2'd%d) ? 16'd%5d :" % (idx, s["frames_per_tick"]))
    w("        16'd500;")
    w("    assign length_ticks =")
    for idx, s in enumerate(songs):
        w("        (sel == 2'd%d) ? 16'd%5d :" % (idx, s["length_ticks"]))
    w("        16'd0;")
    w("endmodule")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")


NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def midi_name(midi):
    return "%s%d" % (NOTE_NAMES[midi % 12], midi // 12 - 1)


def print_key_table(songs):
    """打印每个音落到哪个槽（音名）和八度档位，方便人工核对谱面。"""
    for idx, s in enumerate(songs):
        print("\n[%d] %s（%s%s）"
              % (idx, s["name"], s["file"],
                 "" if s["transpose"] == 0 else "，移调 %+d" % s["transpose"]))
        cells = []
        for ev in s["events"]:
            midi = ev[2]
            cells.append("%-3s→槽%2d/八度%+d"
                         % (midi_name(midi), midi % 12, midi // 12 - BASE_NOTE // 12))
        for i in range(0, len(cells), 4):
            print("    " + "   ".join(cells[i:i + 4]))


def print_off_range(songs):
    """提示超出 12 键音域的（不影响生成，只是换八度）。"""
    for idx, s in enumerate(songs):
        if not s["off_range"]:
            continue
        lo = min(m[2] for m in s["off_range"])
        hi = max(m[2] for m in s["off_range"])
        print("\n  注意 [%d] %s：%d 个音在 %d..%d 之外，音域 %s..%s"
              "（槽位取音名，八度交 LCD 提示）"
              % (idx, s["name"], len(s["off_range"]),
                 BASE_NOTE, BASE_NOTE + KEY_COUNT - 1,
                 midi_name(lo), midi_name(hi)))


def main():
    root = Path(__file__).resolve().parent.parent
    song_dir = root / "fpga_music" / "songs"
    out_path = root / "fpga_music" / "wip" / "sequencer" / "song_rom.v"

    files = sorted(song_dir.glob("*.song"))
    if not files:
        sys.exit("没有找到 %s/*.song" % song_dir)
    if len(files) > SONG_SLOTS:
        sys.exit("曲子 %d 首，超过 ROM 的 %d 个槽位" % (len(files), SONG_SLOTS))

    songs = [parse_song(p) for p in files]
    emit(songs, out_path)

    print("生成 %s" % out_path)
    for idx, s in enumerate(songs):
        print("  [%d] %-18s %2d 事件  %4d tick  %5.1f s  %5.0f BPM  frames/tick=%d%s"
              % (idx, s["name"], len(s["events"]), s["length_ticks"],
                 s["length_ticks"] * 60.0 / (s["bpm"] * TICKS_PER_BEAT),
                 s["bpm"], s["frames_per_tick"],
                 "" if s["transpose"] == 0 else "  移调 %+d" % s["transpose"]))

    print_off_range(songs)

    if "--table" in sys.argv[1:]:
        print_key_table(songs)


if __name__ == "__main__":
    main()
