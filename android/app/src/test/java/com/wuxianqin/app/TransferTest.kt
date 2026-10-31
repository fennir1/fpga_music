package com.wuxianqin.app

import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.test.*
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class TransferTest {
    @Test fun simulatorExercisesDownloadKeysPlaybackAndRecordingMessages() = runTest {
        val wire=SimulatedTransport(backgroundScope)
        val recorder=NoteRecorder()
        val session=ProtocolSession(wire,backgroundScope,{recorder.accept(it)},{})
        session.start()
        val task=async {
            assertEquals(Message.Pong,session.execute(Command.of("PING")))
            assertTrue(session.execute(Command.of("VER")) is Message.Version)
            session.execute(Command.of("KEY",0,62))
            assertEquals(62,(session.execute(Command.of("KEY?")) as Message.Keys).pitches[0])
            val song=Song("test",120,listOf(NoteEvent(1,10,60),NoteEvent(20,10,62)))
            assertEquals(2,session.download(song))
            session.execute(Command.of("S",8))
        }
        runCurrent(); advanceTimeBy(100); runCurrent(); task.await()
        advanceTimeBy(1000); runCurrent()
        assertEquals(2,recorder.notes.size)
        session.close()
    }
    @Test fun streamingErrorNeverSendsCommitAndDisconnects() = runTest {
        val replies=Channel<String>(Channel.UNLIMITED)
        val writes=mutableListOf<String>()
        var closed=false
        val wire=object:LineTransport {
            override suspend fun readLine()=replies.receiveCatching().getOrNull()
            override suspend fun writeLine(line:String) {
                writes+=line
                when { line.startsWith("SB") -> replies.send("RDY"); line.startsWith("E,") -> replies.send("ERR,1") }
            }
            override fun close() {closed=true;replies.close()}
        }
        val session=ProtocolSession(wire,backgroundScope,{},{})
        session.start()
        val task=async { runCatching { session.download(MusicLibrary.songs[0]) } }
        runCurrent(); advanceTimeBy(10); runCurrent()
        assertTrue(task.await().exceptionOrNull() is BoardException)
        assertTrue(closed)
        assertFalse(writes.contains("SE\n"))
        assertEquals(1,writes.count { it.startsWith("E,") })
    }
    @Test fun mismatchedDoneIsRejected() = runTest {
        val replies=Channel<String>(Channel.UNLIMITED)
        val wire=object:LineTransport {
            override suspend fun readLine()=replies.receiveCatching().getOrNull()
            override suspend fun writeLine(line:String) {
                if(line.startsWith("SB")) replies.send("RDY")
                if(line=="SE\n") replies.send("DONE,1")
            }
            override fun close() {replies.close()}
        }
        val session=ProtocolSession(wire,backgroundScope,{},{})
        session.start()
        val task=async {runCatching {session.download(MusicLibrary.songs[0])}}
        runCurrent(); advanceTimeBy(100); runCurrent()
        assertTrue(task.await().isFailure)
    }
}
