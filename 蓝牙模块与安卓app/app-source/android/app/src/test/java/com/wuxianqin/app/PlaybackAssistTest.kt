package com.wuxianqin.app

import org.junit.Assert.*
import org.junit.Test

class PlaybackAssistTest {
    private val song=Song("test",120,listOf(NoteEvent(48,48,60),NoteEvent(144,48,62)))
    @Test fun nextUsesActualFptAndIgnoresUnknownOrStaleSources() {
        val next=PlaybackAssist.next(song,Message.State(true,8,0),0)!!
        assertEquals(60,next.pitch)
        assertEquals(0.5,next.seconds,0.0001)
        assertEquals(62,PlaybackAssist.next(song,Message.State(true,8,48),0)!!.pitch)
        assertNull(PlaybackAssist.next(song,Message.State(true,8,0),2000))
        assertNull(PlaybackAssist.next(song,Message.State(true,0,0),0))
        assertNull(PlaybackAssist.next(null,Message.State(true,8,0),0))
    }
    @Test fun repeatSupportsRtlRunHeldHighAndSimulatorRunLow() {
        for(runningAtEnd in listOf(true,false)) {
            val repeat=RepeatPlayback();repeat.enable(song)
            assertFalse(repeat.observe(Message.State(false,8,0)))
            assertFalse(repeat.observe(Message.State(true,8,48)))
            assertTrue(repeat.observe(Message.State(runningAtEnd,8,192)))
            assertFalse(repeat.observe(Message.State(runningAtEnd,8,192)))
            repeat.restarted()
            assertFalse(repeat.observe(Message.State(true,8,48)))
            assertTrue(repeat.observe(Message.State(runningAtEnd,8,192)))
        }
    }
    @Test fun repeatDisarmsOnEarlyStopTrackChangeAndExplicitStop() {
        val repeat=RepeatPlayback();repeat.enable(song)
        repeat.observe(Message.State(true,8,48))
        assertFalse(repeat.observe(Message.State(false,8,0)))
        assertFalse(repeat.enabled)
        repeat.enable(song);repeat.observe(Message.State(true,1,48));assertFalse(repeat.enabled)
        repeat.enable(song);repeat.disable();assertFalse(repeat.observe(Message.State(true,8,192)))
    }
}
