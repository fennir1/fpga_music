package com.wuxianqin.app.keymap

import com.wuxianqin.app.MusicLibrary

internal data class ScaleMapping(val name: String, val semitones: Int)

internal object KeyMapping {
    val defaults = (60..71).toList()

    fun valid(values: List<Int>?) = values?.size == 12 && values.all { it in 0..127 }

    fun parse(fields: List<String>): List<Int>? {
        val values = fields.map { it.trim().toIntOrNull() ?: return null }
        return values.takeIf(::valid)
    }

    /** A preset is recognized only if every key has the same signed offset. */
    fun identify(values: List<Int>?): ScaleMapping? {
        if (!valid(values)) return null
        val pitches = requireNotNull(values)
        return MusicLibrary.scales.entries.firstNotNullOfOrNull { (name, base) ->
            val delta = pitches.first() - base.first()
            if (pitches.zip(base).all { (pitch, original) -> pitch - original == delta })
                ScaleMapping(name, delta) else null
        }
    }

    fun shift(values: List<Int>?, delta: Int): List<Int>? {
        if (!valid(values)) return null
        // Long arithmetic also rejects overflow instead of wrapping to a valid pitch.
        val shifted = requireNotNull(values).map { it.toLong() + delta }
        return if (shifted.all { it in 0L..127L }) shifted.map(Long::toInt) else null
    }

    fun note(pitch: Int): String {
        require(pitch in 0..127)
        return listOf("C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B")[pitch % 12] + (pitch / 12 - 1)
    }
}

internal enum class DraftStatus { INVALID, UNVERIFIED, MATCHED, PENDING }

/** Last KEY? snapshot and phone draft have separate lifetimes. No board state is inferred. */
internal data class KeymapDraft(
    val fields: List<String> = KeyMapping.defaults.map(Int::toString),
    val observed: List<Int>? = null,
    val edited: Boolean = false
) {
    val pitches: List<Int>? get() = KeyMapping.parse(fields)
    val status: DraftStatus get() = when {
        pitches == null -> DraftStatus.INVALID
        observed == null -> DraftStatus.UNVERIFIED
        pitches == observed -> DraftStatus.MATCHED
        else -> DraftStatus.PENDING
    }

    fun use(values: List<Int>): KeymapDraft {
        require(KeyMapping.valid(values))
        return copy(fields = values.map(Int::toString), edited = values != observed)
    }

    fun edit(index: Int, value: String): KeymapDraft {
        val next = fields.toMutableList().also { it[index] = value }
        return copy(fields = next, edited = KeyMapping.parse(next) != observed || observed == null)
    }

    fun receive(snapshot: List<Int>?): KeymapDraft {
        val valid = snapshot?.takeIf(KeyMapping::valid)
        return when {
            valid == null -> copy(observed = null)
            !edited || pitches == valid -> KeymapDraft(valid.map(Int::toString), valid)
            else -> copy(observed = valid)
        }
    }
}
