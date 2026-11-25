package com.wuxianqin.app

import org.junit.Assert.*
import org.junit.Test

class MusicTest {
    @Test fun libraryExportsV3AndStartsAfterZero() {
        MusicLibrary.songs.forEach { song ->
            song.validate()
            assertTrue(song.text().startsWith("SB,${song.events.size},600\nE,48,"))
            assertTrue(song.text().endsWith("SE\n"))
            assertFalse(song.text().contains("SONG,"))
        }
        assertEquals("KEY,0,127\n",Command.of("KEY",0,127).encode())
        assertTrue(Command.of("KEY?").accepts(Message.Keys((60..71).toList())))
        assertThrows(IllegalArgumentException::class.java) { Command.of("SB",256,500) }
        assertThrows(IllegalArgumentException::class.java) { Command.of("E",0,48,60,20) }
    }
    @Test fun rejectsSlotCollisionPolyphonyAndOverflow() {
        assertThrows(IllegalArgumentException::class.java) { Song("bad",100,listOf(NoteEvent(48,48,60),NoteEvent(50,48,72))).validate() }
        assertThrows(IllegalArgumentException::class.java) { Song("bad",100,(60..64).map { NoteEvent(48,48,it) }).validate() }
        assertThrows(IllegalArgumentException::class.java) { MusicLibrary.songs[0].transpose(100) }
        assertThrows(IllegalArgumentException::class.java) { Song("bad",100,(0..255).map { NoteEvent(48+it*48,1,60) }).validate() }
    }
    @Test fun recorderPairsRolloverAndRetriggerAndClosesHeldNotes() {
        val r=NoteRecorder()
        r.accept(Message.NoteOn(60,0,16777200))
        r.accept(Message.NoteOff(60,20))
        assertEquals(36L,r.notes.single().durationMs)
        assertEquals(1,r.notes.single().velocity)
        r.accept(Message.NoteOn(62,20,40))
        r.accept(Message.NoteOn(62,24,100))
        r.stop(50)
        assertEquals(3,r.notes.size)
        assertEquals(60L,r.notes[1].durationMs)
        assertEquals(50L,r.notes[2].durationMs)
        assertEquals(2,r.repairs)
    }
    @Test fun recordedVelocityScalesToProtocolRange() {
        // 板上来的是 7 位力度；下载协议 E 只有 5 位（1..31），按四舍五入压缩。
        assertEquals(1, NoteRecorder.velocity7To5(0))
        assertEquals(1, NoteRecorder.velocity7To5(1))
        assertEquals(5, NoteRecorder.velocity7To5(20))
        assertEquals(31, NoteRecorder.velocity7To5(127))
    }
    @Test fun recordingPreservesRestsAndSplitsLongDurations() {
        val song=NoteRecorder.toSong(listOf(RecordedNote(60,20,0,4000),RecordedNote(62,24,5000,500)),120)
        assertEquals(listOf(48,303,528),song.events.map { it.start })
        assertEquals(listOf(255,129,48),song.events.map { it.duration })
        assertThrows(IllegalArgumentException::class.java) { NoteRecorder.toSong(emptyList(),100) }
    }
    @Test fun recorderRejectsBoardReset() {
        val r=NoteRecorder(); r.accept(Message.NoteOn(60,20,5000))
        assertThrows(IllegalArgumentException::class.java) { r.accept(Message.NoteOff(60,1)) }
    }
}
