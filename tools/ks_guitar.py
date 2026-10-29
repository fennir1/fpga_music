#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""吉他物理建模（Karplus-Strong 拨弦）的定点原型。

这个文件不是为了"好听"，是为了**先定死算法和参数**：这里的每一条整数运算都和
`fpga_music/src/physical/ks_string.v` 逐位对应（同一套 LFSR、同一种算术右移、
同样的截断），所以它同时是 RTL 的**黄金参考**——`--golden` 导出的样本序列
由 `sim/tb_ks_string.v` 逐样本比对。

算法（每个样本，每条弦）：

    x  = 延迟线在 N - frac/1024 处的线性插值        # 弦
    lp = (x + x_prev) >>> 1                        # 环路低通：高频先衰减
    lp = lp - ((lp*atten + res) >>> 15)            # 每圈衰减一点（res 是乘法的余数）
    mem[ptr] = lp                                  # 写回 = 波往前推一步

衰减必须对**每一个槽位**做（这里写成了每个样本写回时都乘一次，等价于每圈每槽位
一次）。如果只在指针回卷时对那一个样本乘，波形相位每圈漂移半个样本，增益总打在
不同位置上，实测衰减会比设计慢三倍，而且各音不一致。
res 保存乘法的余数：整数截断会让小幅值卡住不衰减，误差累积后小信号照样按指数衰减。

起音：note_on 后先灌 N 个样本的滤波噪声（一次"拨弦"）把延迟线填满，之后闭环。

参数（和 RTL 里同名）：
    ATTEN_DECAY  每圈衰减量：衰减后 = 原值 - 原值*ATTEN_DECAY/32768
    ATTEN_RELEASE 松键后的衰减量（更大 = 掉得更快）
    EXC_LP_SHIFT 激励噪声一阶低通，越大越闷
    EXC_GAIN_Q8  力度 127 时的激励幅度（Q8，142 ≈ 0.55）

用法：
    py tools/ks_guitar.py                 # 渲染演示到 fpga_music/sim/guitar_demo.wav
    py tools/ks_guitar.py --pitch         # 顺便打印每个音的实测音高（自相关）
    py tools/ks_guitar.py --gen-table     # 重新生成 src/physical/note_to_delay.v
    py tools/ks_guitar.py --golden        # 导出 RTL 黄金样本 sim/ks_golden.hex
"""

import math
import struct
import sys
import wave
from pathlib import Path

FS = 48000
DEPTH = 1024
MASK = DEPTH - 1

# 逐圈衰减。延迟线是原地环形缓冲：每个槽位每圈被更新一次，所以系数就是"每圈"的值。
# atten = 32768*(1-0.98) = 656 → 每圈乘 0.98；松键时系数换成 5572（≈ 0.98*0.85）。
ATTEN_DECAY = 656
ATTEN_RELEASE = 5572
EXC_LP_SHIFT = 1           # 激励噪声一阶低通（1 = 温和，0 = 很亮）
EXC_GAIN_Q8 = 142          # 力度 127 的激励幅度 Q8（142/256 = 0.555）
EXC_GAIN_SHIFT = 8         # v = (exc_lp * amp) >> 8，amp = (vel * EXC_GAIN_Q8) >> 7
FRAC_BITS = 10
LFSR_SEED = 0xACE1
QUIET_LIMIT = 4096
QUIET_LEVEL = 8           # |值| < 8 就算静音（-72 dBFS，再低就是量化噪声的极限环）

NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def midi_freq(m):
    return 440.0 * 2.0 ** ((m - 69) / 12.0)


def midi_name(m):
    return "%s%d" % (NOTE_NAMES[m % 12], m // 12 - 1)


def delay_for(midi):
    """返回 (N, frac, 实际基频)。和 note_to_delay.v 同一套算法。

    环路低通 (x + x_prev)/2 自带 0.5 个样本的延迟，所以延迟线取
    N - frac/1024 = fs/f - 0.5，总延迟才正好是 fs/f。
    """
    d = FS / midi_freq(midi) - 0.5
    n_int = int(math.ceil(d))
    frac = int(round((n_int - d) * (1 << FRAC_BITS)))
    if frac >= (1 << FRAC_BITS):
        n_int += 1
        frac = 0
    if n_int > DEPTH:
        raise ValueError("音太低：%d 需要 %d 点延迟，缓冲只有 %d" % (midi, n_int, DEPTH))
    return n_int, frac, FS / (n_int - frac / float(1 << FRAC_BITS))


class KSString:
    """一条弦。接口、位宽、移位方向都和 ks_string.v 一致。"""

    def __init__(self):
        self.mem = [0] * DEPTH
        self.ptr = 0
        self.n_int = 200
        self.frac = 0
        self.active = False      # 正在发声（按住或余音）
        self.damping = False     # 松键后：每圈多损失一点
        self.fill_left = 0
        self.exc_lp = 0
        self.x_prev = 0
        self.quiet = 0
        self.amp = 0
        self.res = 0             # 衰减乘法的误差累积（等价于小数位保留）
        self.lfsr = LFSR_SEED

    def note_on(self, midi, vel=100, n_int=None, frac=None):
        if n_int is None:
            self.n_int, self.frac, _ = delay_for(midi)
        else:
            self.n_int, self.frac = n_int, frac
        self.ptr = 0
        self.x_prev = 0
        self.exc_lp = 0
        self.active = True
        self.damping = False
        self.quiet = 0
        self.amp = (vel * EXC_GAIN_Q8) >> 7
        self.res = 0
        self.fill_left = self.n_int

    def note_off(self):
        if self.active:
            self.damping = True

    def next_noise(self):
        """16 位最大长度 LFSR，输出有符号 16 位（s - 32768）。"""
        b = ((self.lfsr >> 0) ^ (self.lfsr >> 2) ^ (self.lfsr >> 3) ^ (self.lfsr >> 5)) & 1
        self.lfsr = ((self.lfsr >> 1) | (b << 15)) & 0xFFFF
        return self.lfsr - 32768

    def step(self):
        """推进一个样本，返回输出（每次调用产生一个 RTL sample_valid 样本）。"""
        if not self.active:
            return 0

        if self.fill_left > 0:
            # 灌噪声：一阶低通，再乘力度，写进延迟线
            noise = self.next_noise()
            if EXC_LP_SHIFT > 0:
                self.exc_lp += (noise - self.exc_lp) >> EXC_LP_SHIFT
            else:
                self.exc_lp = noise
            v = (self.exc_lp * self.amp) >> EXC_GAIN_SHIFT
            self.mem[self.ptr] = v
            self.ptr += 1
            self.fill_left -= 1
            if self.fill_left == 0:
                self.ptr = 0
            return v

        # ---- 闭环 ----
        i0 = self.ptr
        i1 = (self.ptr + 1) % self.n_int      # 环形延迟线：越过末尾接回 0
        a = self.mem[i0]
        b = self.mem[i1]
        x = a + (((b - a) * self.frac) >> FRAC_BITS)   # 分数延迟插值
        lp = (x + self.x_prev) >> 1                    # 环路低通
        self.x_prev = x
        # 逐样本衰减，res 吃掉整数除法的余数，保证长期衰减率精确
        a_att = ATTEN_RELEASE if self.damping else ATTEN_DECAY
        tot = lp * a_att + self.res
        c = tot >> 15
        self.res = tot - (c << 15)
        lp -= c
        self.ptr += 1
        if self.ptr >= self.n_int:                     # 绕一圈，回到开头
            self.ptr = 0
        self.mem[i0] = lp

        # 静音检测：连续 QUIET_LIMIT 个样本都很小就收弦
        self.quiet = self.quiet + 1 if -QUIET_LEVEL < lp < QUIET_LEVEL else 0
        if self.quiet > QUIET_LIMIT:
            self.active = False
        return lp


def render(events, total_s, poly=6):
    """events: [(start_s, midi, dur_s, vel)]；松键后让余音自然衰减。"""
    n = int(total_s * FS)
    out = [0] * n
    strings = [KSString() for _ in range(poly)]
    release_at = {}

    ev = sorted(events)
    idx = 0
    for i in range(n):
        t = i / float(FS)
        while idx < len(ev) and ev[idx][0] <= t:
            start, midi, dur, vel = ev[idx]
            idx += 1
            free = [s for s in strings if not s.active]
            if free:
                s = free[0]
            else:                       # 抢弦：抢最短的那条（余音最少）
                s = min(strings, key=lambda q: q.n_int)
            s.note_on(midi, vel)
            release_at[id(s)] = start + dur
        acc = 0
        for s in strings:
            if s.active and id(s) in release_at and t >= release_at[id(s)]:
                s.note_off()
            acc += s.step()
        out[i] = acc

    peak = max(1, max(abs(v) for v in out))
    scale = 0.85 * 32767.0 / peak
    data = bytearray()
    for v in out:
        s = int(v * scale)
        data += struct.pack("<h", max(-32768, min(32767, s)))
    return data


def write_wav(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(FS)
        w.writeframes(bytes(data))


def measure_pitch(midi, vel=110, seconds=0.6):
    """单独弹一个音，用自相关估基频（零交叉会被残存的高次谐波带偏，不能用）。"""
    s = KSString()
    s.note_on(midi, vel)
    buf = [s.step() for _ in range(int(seconds * FS))]
    seg = buf[int(0.15 * FS):int(0.35 * FS)]
    lo, hi = 40, 1200
    best = (None, -1)
    for lag in range(int(FS / hi), int(FS / lo)):
        acc = 0
        for i in range(0, len(seg) - lag, 3):
            acc += seg[i] * seg[i + lag]
        if acc > best[1]:
            best = (lag, acc)
    return FS / best[0]


def demo_events():
    """C 大调分解和弦 + 小星星头两小节 + 一个四音和弦（错开 25 ms 像扫弦）。"""
    ev = []
    t = 0.10
    for m in (60, 64, 67, 72, 67, 64):
        ev.append((t, m, 0.9, 100))
        t += 0.35
    t += 0.4
    for m, d in ((60, 0.5), (60, 0.5), (67, 0.5), (67, 0.5), (69, 0.5), (69, 0.5), (67, 1.0)):
        ev.append((t, m, d * 0.95, 105))
        t += d
    t += 0.5
    for k, m in enumerate((48, 55, 60, 64)):
        ev.append((t + k * 0.025, m, 1.6, 100))
    t += 2.0
    return ev, t


def gen_table(path):
    """生成 note_to_delay.v（128 项：N、frac）。"""
    lo, hi = 31, 108            # 31 = G1 是 1024 点缓冲的下限，108 = C8
    rows = []
    for m in range(128):
        mm = min(max(m, lo), hi)
        n_int, frac, f_act = delay_for(mm)
        rows.append((mm, n_int, frac, f_act, midi_name(mm)))

    lines = []
    lines.append("// MIDI note number -> Karplus-Strong delay-line length.")
    lines.append("// Generated offline by tools/ks_guitar.py --gen-table. Do not edit.")
    lines.append("// Fs = 48000 Hz. delay = fs / f - 0.5 (the loop one-pole already")
    lines.append("// contributes half a sample of delay). N = integer part (1024-deep line),")
    lines.append("// frac = fractional part in Q%d. Notes below %d are clamped up to it"
                 % (FRAC_BITS, lo))
    lines.append("// because they would need a line longer than 1024 samples.")
    lines.append("module note_to_delay (")
    lines.append("    input  wire [6:0]  note_id,")
    lines.append("    output reg  [9:0]  delay_int,")
    lines.append("    output reg  [9:0]  delay_frac")
    lines.append(");")
    lines.append("    always @(*) begin")
    lines.append("        case (note_id)")
    for m in range(128):
        mm, n_int, frac, f_act, nm = rows[m]
        tail = "" if mm == m else "  // clamp <- %s" % nm
        lines.append("            7'd%d: begin delay_int = 10'd%d; delay_frac = 10'd%d; end // %s, %.3f Hz%s"
                     % (m, n_int, frac, nm, f_act, tail))
    lines.append("            default: begin delay_int = 10'd184; delay_frac = 10'd512; end")
    lines.append("        endcase")
    lines.append("    end")
    lines.append("endmodule")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("已生成 %s" % path)


def gen_golden(path, midi, samples, vel=104):
    """导出单个音的样本序列给 tb_ks_string 逐样本比对。

    第 1 行是 N 和 frac，之后每行一个 16 位有符号样本（十六进制补码）。
    """
    n_int, frac, _ = delay_for(midi)
    s = KSString()
    s.note_on(midi, vel)
    lines = ["%04x" % n_int, "%04x" % frac]
    lines.append("%04x" % (vel * EXC_GAIN_Q8 >> 7))
    for _ in range(samples):
        lines.append("%04x" % (s.step() & 0xFFFF))
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("已生成 %s（MIDI %d = %s，N=%d frac=%d，%d 个样本）"
          % (path, midi, midi_name(midi), n_int, frac, samples))


def main():
    root = Path(__file__).resolve().parent.parent
    sim = root / "fpga_music" / "sim"

    if "--gen-table" in sys.argv[1:]:
        gen_table(root / "fpga_music" / "src" / "physical" / "note_to_delay.v")
        return

    if "--golden" in sys.argv[1:]:
        gen_golden(sim / "ks_golden.hex", 60, 6000)
        return

    if "--pitch" in sys.argv[1:]:
        for m in (48, 55, 60, 64, 67, 72):
            f_meas = measure_pitch(m)
            f_exp = midi_freq(m)
            print("MIDI %2d  期望 %7.2f Hz  实测 %7.2f Hz  偏差 %+5.1f 音分"
                  % (m, f_exp, f_meas, 1200 * math.log(f_meas / f_exp, 2)))

    ev, dur = demo_events()
    out = sim / "guitar_demo.wav"
    write_wav(out, render(ev, dur))
    print("已生成 %s  (%.1f s)" % (out, dur))


if __name__ == "__main__":
    main()
