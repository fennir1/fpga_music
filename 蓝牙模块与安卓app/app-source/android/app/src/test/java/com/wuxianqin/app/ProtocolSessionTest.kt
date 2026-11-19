package com.wuxianqin.app

import java.io.IOException
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.test.*
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ProtocolSessionTest {
    private class FakeTransport : LineTransport {
        val incoming = Channel<String>(Channel.UNLIMITED)
        val writes = mutableListOf<String>()
        var closed = false
        override suspend fun readLine(): String? = incoming.receiveCatching().getOrNull()
        override suspend fun writeLine(line: String) { check(!closed); writes += line }
        override fun close() { closed = true; incoming.close() }
    }

    @Test fun pushesAndWrongRepliesDoNotCompleteCommandAndWritesAreSerialized() = runTest {
        val wire = FakeTransport()
        val messages = mutableListOf<Message>()
        val session = ProtocolSession(wire, backgroundScope, { messages += it }, {})
        session.start()
        val first = async { session.execute(Command.of("PING")) }
        val second = async { session.execute(Command.of("V",96)) }
        runCurrent()
        assertEquals(listOf("PING\n"), wire.writes)
        listOf("STATE,1,8,96", "K,60,20,1534", "KO,60,1820", "MUSIC R=1", "OK").forEach { wire.incoming.send(it) }
        runCurrent()
        assertFalse(first.isCompleted)
        wire.incoming.send("PONG")
        runCurrent()
        assertEquals(Message.Pong, first.await())
        assertEquals(listOf("PING\n", "V,96\n"), wire.writes)
        assertFalse(second.isCompleted)
        wire.incoming.send("OK")
        runCurrent()
        assertEquals(Message.Ok, second.await())
        assertTrue(messages.contains(Message.State(true,8,96)))
        session.close()
    }

    @Test fun queryTimeoutKeepsSessionAndIgnoresLateValue() = runTest {
        val wire = FakeTransport()
        val session = ProtocolSession(wire, backgroundScope, {}, {}, timeoutMs = 1000)
        session.start()
        val query = async { session.query(Command.of("GET", 9), 50) }
        runCurrent()
        advanceTimeBy(100); runCurrent()
        assertNull(query.await())
        assertFalse(wire.closed)
        // 迟到的 VAL 不能完成别的命令，也不能把连接弄坏
        wire.incoming.send("VAL,9,64,1")
        runCurrent()
        val ping = async { session.execute(Command.of("PING")) }
        runCurrent()
        wire.incoming.send("PONG")
        runCurrent()
        assertEquals(Message.Pong, ping.await())
        assertFalse(wire.closed)
        session.close()
    }

    @Test fun boardErrorKeepsSessionUsable() = runTest {
        val wire = FakeTransport()
        val session = ProtocolSession(wire, backgroundScope, {}, {})
        session.start()
        val first = async { runCatching { session.execute(Command.of("S",8)) } }
        runCurrent()
        wire.incoming.send("ERR,3")
        runCurrent()
        assertEquals(3, (first.await().exceptionOrNull() as BoardException).code)
        assertFalse(wire.closed)
        val next = async { session.execute(Command.of("X")) }
        runCurrent()
        wire.incoming.send("OK")
        runCurrent()
        assertEquals(Message.Ok, next.await())
        session.close()
    }

    @Test fun timeoutClosesAndRejectsQueuedCommandToPreventLateOkMisattribution() = runTest {
        val wire = FakeTransport()
        var reason = ""
        val session = ProtocolSession(wire, backgroundScope, {}, { reason = it })
        session.start()
        val first = async { runCatching { session.execute(Command.of("V",96)) } }
        val second = async { runCatching { session.execute(Command.of("F",2)) } }
        runCurrent()
        advanceTimeBy(1001)
        runCurrent()
        assertTrue(first.await().isFailure)
        assertTrue(second.await().isFailure)
        assertTrue(wire.closed)
        assertTrue(reason.contains("超时"))
        assertEquals(listOf("V,96\n"), wire.writes)
    }

    @Test fun disconnectFailsPendingRequestImmediately() = runTest {
        val wire = FakeTransport()
        val session = ProtocolSession(wire, backgroundScope, {}, {})
        session.start()
        val request = async { runCatching { session.execute(Command.of("VER")) } }
        runCurrent()
        wire.incoming.close()
        runCurrent()
        assertTrue(request.await().exceptionOrNull() is IOException)
        assertTrue(wire.closed)
    }

    @Test fun cancelledInFlightCommandInvalidatesConnection() = runTest {
        val wire = FakeTransport()
        val session = ProtocolSession(wire, backgroundScope, {}, {})
        session.start()
        val request = launch { session.execute(Command.of("PING")) }
        runCurrent()
        request.cancelAndJoin()
        assertTrue(wire.closed)
    }
    @Test fun watchdogClosesTransportEvenWhenNativeWriteDoesNotCooperateWithCancellation() = runTest {
        val released = CompletableDeferred<Unit>()
        var closed = false
        val transport = object : LineTransport {
            override suspend fun readLine(): String? { awaitCancellation() }
            override suspend fun writeLine(line: String) {
                withContext(NonCancellable) { released.await() }
            }
            override fun close() { closed = true; released.complete(Unit) }
        }
        val session = ProtocolSession(transport, backgroundScope, {}, {})
        session.start()
        val request = async { runCatching { session.execute(Command.of("PING")) } }
        runCurrent()
        advanceTimeBy(1001)
        runCurrent()
        assertTrue(closed)
        assertTrue(request.await().isFailure)
    }

}
