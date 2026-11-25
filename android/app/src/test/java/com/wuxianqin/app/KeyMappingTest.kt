package com.wuxianqin.app

import com.wuxianqin.app.keymap.*
import org.junit.Assert.*
import org.junit.Test

class KeyMappingTest {
    @Test fun recognizesEveryPresetAndSignedShift() {
        MusicLibrary.scales.forEach { (name, pitches) ->
            listOf(-12, -1, 0, 1, 12).forEach { delta ->
                assertEquals(ScaleMapping(name, delta), KeyMapping.identify(pitches.map { it + delta }))
            }
        }
    }

    @Test fun customIntervalsAreNeverReportedAsAPreset() {
        val altered = KeyMapping.defaults.toMutableList().also { it[5]++ }
        assertNull(KeyMapping.identify(altered))
        assertNull(KeyMapping.identify(listOf(60, 62)))
        assertNull(KeyMapping.identify((120..131).toList()))
        assertNull(KeyMapping.identify(null))
    }

    @Test fun parsingRejectsMissingFractionalAndOutOfRangeNotes() {
        assertNull(KeyMapping.parse(listOf("60")))
        listOf("", "60.5", "-1", "128", "9999999999999999999999").forEach { bad ->
            assertNull(KeyMapping.parse(KeyMapping.defaults.map(Int::toString).toMutableList().also { it[3] = bad }))
        }
        assertEquals(KeyMapping.defaults, KeyMapping.parse(KeyMapping.defaults.map { " $it " }))
    }

    @Test fun transpositionRejectsBothLimitsWithoutClippingOrWrapping() {
        assertNull(KeyMapping.shift((0..11).toList(), -1))
        assertNull(KeyMapping.shift((116..127).toList(), 1))
        assertNull(KeyMapping.shift(KeyMapping.defaults, Int.MAX_VALUE))
        assertNull(KeyMapping.shift(null, 1))
        assertEquals((59..70).toList(), KeyMapping.shift(KeyMapping.defaults, -1))
    }

    @Test fun firstReadReplacesUntouchedDefaultDraft() {
        val actual = MusicLibrary.scales.getValue("五声音阶")
        val draft = KeymapDraft().receive(actual)
        assertEquals(actual, draft.pitches)
        assertEquals(DraftStatus.MATCHED, draft.status)
        assertFalse(draft.edited)
    }

    @Test fun refreshPreservesUnsavedEditsWhileUpdatingDeviceSnapshot() {
        val edited = KeymapDraft().receive(KeyMapping.defaults).edit(0, "72")
        val changedOnBoard = MusicLibrary.scales.getValue("大调音阶")
        val refreshed = edited.receive(changedOnBoard)
        assertEquals(edited.fields, refreshed.fields)
        assertEquals(changedOnBoard, refreshed.observed)
        assertEquals(DraftStatus.PENDING, refreshed.status)
    }

    @Test fun offlinePresetIsPreservedOnConnecting() {
        val offline = KeymapDraft().use(MusicLibrary.scales.getValue("蓝调音阶"))
        assertEquals(DraftStatus.UNVERIFIED, offline.status)
        assertEquals(offline.fields, offline.receive(KeyMapping.defaults).fields)
        assertEquals(DraftStatus.PENDING, offline.receive(KeyMapping.defaults).status)
    }

    @Test fun matchingReadbackConfirmsDraftButDisconnectRemovesConfidence() {
        val changed = KeymapDraft().receive(KeyMapping.defaults).use((61..72).toList())
        val confirmed = changed.receive((61..72).toList())
        assertEquals(DraftStatus.MATCHED, confirmed.status)
        assertFalse(confirmed.edited)
        val disconnected = confirmed.receive(null)
        assertEquals(confirmed.fields, disconnected.fields)
        assertNull(disconnected.observed)
        assertEquals(DraftStatus.UNVERIFIED, disconnected.status)
    }

    @Test fun failedApplyKeepsDraftForRetryAndDoesNotConfirmAnything() {
        val changed = KeymapDraft().receive(KeyMapping.defaults).use((62..73).toList())
        val failed = changed.receive(null)
        assertEquals(changed.pitches, failed.pitches)
        assertTrue(failed.edited)
        assertEquals(DraftStatus.UNVERIFIED, failed.status)
        assertEquals(DraftStatus.MATCHED, failed.receive(changed.pitches).status)
    }

    @Test fun invalidDraftSurvivesRefreshUntilExplicitlyRestored() {
        val draft = KeymapDraft().receive(KeyMapping.defaults).edit(2, "")
        assertEquals(DraftStatus.INVALID, draft.receive((61..72).toList()).status)
        assertEquals(DraftStatus.MATCHED, draft.use(KeyMapping.defaults).status)
    }

    @Test fun untouchedDraftTracksLaterDeviceReadback() {
        val draft = KeymapDraft().receive(KeyMapping.defaults).receive((59..70).toList())
        assertEquals((59..70).toList(), draft.pitches)
        assertEquals(DraftStatus.MATCHED, draft.status)
    }

    @Test fun noteNamesUseMidiConventionAcrossOctaves() {
        assertEquals("C4", KeyMapping.note(60))
        assertEquals("C♯4", KeyMapping.note(61))
        assertEquals("B4", KeyMapping.note(71))
        assertEquals("C5", KeyMapping.note(72))
        assertEquals("C-1", KeyMapping.note(0))
        assertEquals("G9", KeyMapping.note(127))
    }
}
