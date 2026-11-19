package com.wuxianqin.app

import com.wuxianqin.app.features.PianoLayout
import org.junit.Assert.*
import org.junit.Test

class PianoLayoutTest {
    @Test fun chromaticRangeIncludesBothEndCsAndTenBlackKeys() {
        val layout = PianoLayout(48, 2)
        assertEquals("C3 — C5", layout.rangeLabel)
        assertEquals(25, layout.keyCount)
        assertEquals(15, layout.whiteKeys().size)
        assertEquals(10, layout.blackKeys().size)
        assertEquals((48..72).toList(), (layout.whiteKeys() + layout.blackKeys()).map { it.pitch }.sorted())
    }

    @Test fun everyDrawnKeyCenterHitsTheSamePitch() {
        for (octaves in 1..2) {
            val layout = PianoLayout(60, octaves)
            layout.whiteKeys().forEach { assertEquals(it.pitch, layout.hit(it.left + it.width / 2, .9f)) }
            layout.blackKeys().forEach { assertEquals(it.pitch, layout.hit(it.left + it.width / 2, .3f)) }
        }
    }

    @Test fun blackKeysDoNotCoverWhiteKeyLowerHalfOrMissingSemitoneGaps() {
        val layout = PianoLayout(60, 1)
        val cSharp = layout.blackKeys().first()
        assertEquals(61, layout.hit(cSharp.left + cSharp.width / 2, .3f))
        assertEquals(62, layout.hit(cSharp.left + cSharp.width * .8f, .9f))
        assertEquals(64, layout.hit(2.9f / 8, .2f)) // E–F boundary has no black key.
        assertEquals(71, layout.hit(6.9f / 8, .2f)) // B–C boundary has no black key.
    }

    @Test fun leavingCanvasAndInvalidNumbersNeverTriggerANote() {
        val layout = PianoLayout()
        for ((x, y) in listOf(-.01f to .5f, 1f to .5f, .5f to -1f, .5f to 1f,
            Float.NaN to .5f, .5f to Float.POSITIVE_INFINITY)) assertNull(layout.hit(x, y))
        assertTrue(runCatching { PianoLayout(61, 2) }.isFailure)
        assertTrue(runCatching { PianoLayout(120, 2) }.isFailure)
    }
}
