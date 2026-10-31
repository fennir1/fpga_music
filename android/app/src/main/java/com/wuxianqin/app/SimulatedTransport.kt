package com.wuxianqin.app

import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel

/** In-memory protocol fixture, not a hardware emulator or audio synthesizer. */
class SimulatedTransport(parent: CoroutineScope) : LineTransport {
    private val scope = CoroutineScope(parent.coroutineContext + SupervisorJob(parent.coroutineContext[Job]))
    private val incoming = Channel<String>(Channel.UNLIMITED)
    private val keys = (60..71).toMutableList()
    private var expected: Int? = null
    private var fpt = 600
    private val events = mutableListOf<NoteEvent>()
    private var valid = false
    private var running = false
    private var song = 0
    private var tick = 0
    private var playback: Job? = null
    private var ms = 0
    init {
        scope.launch { while (isActive) { delay(500); emit("STATE,${if(running) 1 else 0},$song,$tick") } }
    }
    private fun emit(line: String) { incoming.trySend(line) }
    override suspend fun readLine(): String? = incoming.receiveCatching().getOrNull()
    override suspend fun writeLine(line: String) {
        val parts = line.trimEnd('\n').split(',')
        val args = parts.drop(1).map { it.toInt() }.toIntArray()
        val command = try { Command.of(parts[0], *args) } catch (_: IllegalArgumentException) { emit("ERR,1"); return }
        when (command.name) {
            "PING" -> emit("PONG")
            "VER" -> emit("VER,SIMULATOR-0.2")
            "KEY" -> { keys[args[0]] = args[1]; emit("OK") }
            "KEY?" -> emit("KEYS," + keys.joinToString(","))
            "SB" -> { valid = false; expected = args[0]; fpt = args[1]; events.clear(); emit("RDY") }
            "E" -> when {
                expected == null -> emit("ERR,6")
                events.size >= (expected ?: 0) -> emit("ERR,5")
                else -> events += NoteEvent(args[0],args[1],args[2],args[3])
            }
            "SE" -> when {
                expected == null -> emit("ERR,6")
                expected != events.size -> { valid = false; expected = null; emit("ERR,4") }
                else -> { valid = true; expected = null; emit("DONE,${events.size}") }
            }
            "SA" -> { expected = null; valid = false; emit("OK") }
            "S" -> {
                if (args[0] == 8 && !valid) { emit("ERR,3"); return }
                stopPlayback()
                song = args[0]; running = true
                val chosen = if(song == 8) Song("下载槽", (60000/fpt).coerceIn(30,240),events.toList(),fpt) else MusicLibrary.songs[song % 3]
                playback = scope.launch {
                    val timeline = chosen.events.flatMap { listOf(Triple(it.start,true,it),Triple(it.start+it.duration,false,it)) }.sortedBy { it.first }
                    var last = 0
                    for ((at,on,event) in timeline) {
                        delay(((at-last)*chosen.fpt*1000L/48000).coerceAtLeast(1))
                        ms = ((ms + (at-last)*chosen.fpt*1000L/48000) % 16777216).toInt()
                        tick = at; last = at
                        emit(if(on) "K,${event.pitch},${event.velocity},$ms" else "KO,${event.pitch},$ms")
                    }
                    running = false; emit("STATE,0,$song,$tick")
                }
                emit("OK"); emit("STATE,1,$song,0")
            }
            "X" -> { stopPlayback(); emit("OK"); emit("STATE,0,$song,0") }
            else -> emit("OK")
        }
    }
    private fun stopPlayback() { playback?.cancel(); running = false; tick = 0 }
    fun tap(pitch: Int) {
        if (running) return
        scope.launch {
            ms = (ms + 200) % 16777216; emit("K,$pitch,20,$ms")
            delay(250)
            ms = (ms + 250) % 16777216; emit("KO,$pitch,$ms")
        }
    }
    override fun close() { scope.cancel(); incoming.close() }
}
