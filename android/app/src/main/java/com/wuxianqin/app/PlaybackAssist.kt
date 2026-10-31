package com.wuxianqin.app

import kotlin.math.ceil

data class UpcomingNote(val pitch: Int, val seconds: Double)

object PlaybackAssist {
    /** Approximate only: STATE arrives at 500ms intervals and does not include tempo. */
    fun next(song: Song?, board: Message.State?, ageMs: Long): UpcomingNote? {
        if(song==null || board==null || !board.running || board.song!=8 || ageMs>1500) return null
        val tickMs=song.fpt*1000.0/48000
        val estimated=board.tick+ageMs.coerceAtLeast(0)/tickMs
        val event=song.events.firstOrNull { it.start>estimated } ?: return null
        return UpcomingNote(event.pitch,ceil((event.start-estimated)*tickMs/100.0)/10.0)
    }
}

/** App-driven repeat, deliberately disarmed on early stop, missing STATE or track changes. */
class RepeatPlayback {
    var enabled=false; private set
    private var armed=false
    private var endTick=0
    private var awaitingRestart=false
    fun enable(song: Song) {
        song.validate()
        enabled=true; armed=false; awaitingRestart=false
        endTick=song.events.maxOf { it.start+it.duration }
    }
    fun disable() { enabled=false; armed=false; awaitingRestart=false }
    fun restarted() { awaitingRestart=false; armed=true }
    fun observe(state: Message.State): Boolean {
        if(!enabled) return false
        if(state.song!=8) { disable(); return false }
        if(awaitingRestart) return false
        if(state.running) armed=true
        if(!armed) return false // Ignore idle snapshot queued before S,8.
        if(state.tick>=endTick) {
            armed=false; awaitingRestart=true
            return true // Current RTL keeps run=1 after song_end; use the known final release tick.
        }
        if(!state.running) disable() // Early hardware stop/reset.
        return false
    }
}
