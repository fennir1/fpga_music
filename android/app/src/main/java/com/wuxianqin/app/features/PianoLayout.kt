package com.wuxianqin.app.features

/** Geometry shared by painting and hit testing. MIDI middle C is C4 (60). */
data class PianoLayout(val baseNote: Int = 48, val octaves: Int = 2) {
    init {
        require(octaves in 1..2)
        require(baseNote in 0..127 && baseNote % 12 == 0 && baseNote + octaves * 12 <= 127)
    }

    val notes: List<Int> get() = (baseNote..baseNote + octaves * 12).toList()
    val whiteNotes: List<Int> get() = notes.filterNot(::isBlack)
    val rangeLabel: String get() = "${noteName(baseNote)} — ${noteName(baseNote + octaves * 12)}"
    val keyCount: Int get() = octaves * 12 + 1

    data class Key(val pitch: Int, val left: Float, val width: Float, val height: Float)

    fun whiteKeys(): List<Key> {
        val width = 1f / whiteNotes.size
        return whiteNotes.mapIndexed { index, pitch -> Key(pitch, index * width, width, 1f) }
    }

    fun blackKeys(): List<Key> {
        val whiteWidth = 1f / whiteNotes.size
        return notes.filter(::isBlack).map { pitch ->
            val boundary = whiteNotes.count { it < pitch } * whiteWidth
            Key(pitch, boundary - whiteWidth * .32f, whiteWidth * .64f, .62f)
        }
    }

    /** Normalized coordinates; black keys win only within their actual rectangle. */
    fun hit(x: Float, y: Float): Int? {
        if (!x.isFinite() || !y.isFinite() || x < 0f || x >= 1f || y < 0f || y >= 1f) return null
        return blackKeys().firstOrNull { x >= it.left && x < it.left + it.width && y < it.height }?.pitch
            ?: whiteNotes[(x * whiteNotes.size).toInt().coerceAtMost(whiteNotes.lastIndex)]
    }

    companion object {
        fun isBlack(pitch: Int): Boolean = pitch % 12 in setOf(1, 3, 6, 8, 10)
        fun noteName(pitch: Int): String {
            val names = listOf("C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B")
            return names[pitch % 12] + (pitch / 12 - 1)
        }
    }
}
