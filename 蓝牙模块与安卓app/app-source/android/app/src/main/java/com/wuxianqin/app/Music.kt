package com.wuxianqin.app

import kotlin.math.roundToInt

data class NoteEvent(val start: Int, val duration: Int, val pitch: Int, val velocity: Int = 20)
data class Song(val name: String, val bpm: Int, val events: List<NoteEvent>, val fptOverride: Int? = null) {
    val fpt: Int get() = fptOverride ?: (60000 / bpm)
    fun validate(): Song {
        require(bpm in 30..240) { "速度应为 30–240 BPM" }
        require(fpt in 1..32767) { "fpt 应在 1–32767" }
        require(events.size in 1..255) { "曲谱需含 1–255 个音符事件" }
        events.forEach { Command.of("E", it.start, it.duration, it.pitch, it.velocity) }
        require(events.zipWithNext().all { (a,b) -> a.start <= b.start }) { "事件需按起始时间排序" }
        val active = mutableListOf<NoteEvent>()
        events.forEach { event ->
            active.removeAll { it.start + it.duration <= event.start }
            require(active.none { it.pitch % 12 == event.pitch % 12 }) { "同音名的重叠事件占用同一键槽，请简化曲谱" }
            require(active.size < 4) { "同时发声不能超过四个音" }
            active += event
        }
        return this
    }
    fun transpose(semitones: Int): Song = copy(events = events.map { it.copy(pitch = it.pitch + semitones) }).validate()
    fun text(): String {
        validate()
        return buildString {
            append(Command.of("SB", events.size, fpt).encode())
            events.forEach { append(Command.of("E", it.start, it.duration, it.pitch, it.velocity).encode()) }
            append("SE\n")
        }
    }
}

object MusicLibrary {
    private fun melody(name: String, notes: List<Int>): Song = Song(name, 100,
        notes.mapIndexed { i, p -> NoteEvent(48 + i * 48, 42, p) })
    val songs = listOf(
        melody("小星星 · 简谱节选", listOf(60,60,67,67,69,69,67,65,65,64,64,62,62,60)),
        melody("欢乐颂 · 简谱节选", listOf(64,64,65,67,67,65,64,62,60,60,62,64,64,62,62)),
        melody("C 大调练习", listOf(60,62,64,65,67,69,71,72,71,69,67,65,64,62,60))
    )
    val scales = linkedMapOf(
        "连续半音" to (60..71).toList(),
        "五声音阶" to listOf(60,62,64,67,69,72,74,76,79,81,84,86),
        "大调音阶" to listOf(60,62,64,65,67,69,71,72,74,76,77,79),
        "蓝调音阶" to listOf(60,63,65,66,67,70,72,75,77,78,79,82)
    )
}

data class RecordedNote(val pitch: Int, val velocity: Int, val startMs: Long, val durationMs: Long)

/** Board timestamps, not arrival time. Modular deltas support the 24-bit clock rollover. */
class NoteRecorder {
    private data class Open(val at: Long, val velocity: Int)
    private val open = mutableMapOf<Int, Open>()
    private var previous: Int? = null
    private var elapsed = 0L
    private var origin: Long? = null
    val notes = mutableListOf<RecordedNote>()
    var repairs = 0; private set
    private fun time(ms: Int): Long {
        previous?.let {
            val delta = (ms - it + 16777216) % 16777216
            require(delta <= 8388608) { "设备时间倒退或已复位，请重新录制" }
            elapsed += delta
        }
        previous = ms
        return elapsed
    }
    fun accept(message: Message) {
        when (message) {
            is Message.NoteOn -> {
                val at = time(message.ms)
                if (origin == null) origin = at
                if (open.containsKey(message.pitch)) { finish(message.pitch, at); repairs++ }
                open[message.pitch] = Open(at, message.velocity)
            }
            is Message.NoteOff -> finish(message.pitch, time(message.ms))
            else -> Unit
        }
    }
    private fun finish(pitch: Int, at: Long) {
        val start = open.remove(pitch) ?: return
        // 板上来的是 7 位力度（0..127）；这里保留原值，导出时再压到协议 5 位。
        notes += RecordedNote(pitch, start.velocity.coerceIn(1,127), start.at - (origin ?: 0), (at - start.at).coerceAtLeast(1))
    }
    fun stop(extraMs: Long = 0) {
        open.keys.toList().forEach { pitch -> finish(pitch, elapsed + extraMs.coerceAtLeast(0)); repairs++ }
    }
    val count get() = notes.size + open.size
    companion object {
        /** 板上的 7 位力度压到协议 E 的 5 位；四舍五入而不是截断，保留强弱层次。 */
        fun velocity7To5(v: Int): Int = ((v.coerceIn(0,127) + 2) / 4).coerceIn(1,31)
        fun toSong(notes: List<RecordedNote>, bpm: Int): Song {
            require(bpm in 30..240)
            val events = notes.flatMap { note ->
                var start = 48 + (note.startMs * bpm * 48 / 60000.0).roundToInt()
                var ticks = (note.durationMs * bpm * 48 / 60000.0).roundToInt().coerceAtLeast(1)
                buildList {
                    while (ticks > 0) {
                        val duration = ticks.coerceAtMost(255)
                        add(NoteEvent(start, duration, note.pitch, velocity7To5(note.velocity)))
                        start += duration; ticks -= duration
                        require(size <= 255) { "录音过长，请缩短后重录" }
                    }
                }
            }.sortedBy { it.start }
            return Song("我的演奏", bpm, events).validate()
        }
    }
}
