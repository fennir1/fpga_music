package com.wuxianqin.app

import org.junit.Assert.*
import org.junit.Test

class ProtocolTest {
    @Test fun phaseOneCommandsEncodeAndValidate() {
        listOf("PING", "VER", "X").forEach { assertEquals("$it\n", Command.of(it).encode()) }
        val ranges = mapOf("T" to listOf(0,1,2,3,4,5,7), "V" to listOf(0,96,127),
            "O" to listOf(-2,0,2), "F" to listOf(0,1,2,3), "B" to listOf(0,1),
            "M" to listOf(0,1), "L" to listOf(0,1), "S" to listOf(0,1,2,3,4,5,8))
        ranges.forEach { (name, values) -> values.forEach {
            assertEquals("$name,$it\n", Command.of(name, it).encode())
        } }
        listOf("T" to 6, "V" to 128, "O" to -3, "F" to 4, "B" to 2,
            "M" to -1, "L" to 2, "S" to 6, "S" to 7, "V" to 65536).forEach { (name, value) ->
            assertThrows(IllegalArgumentException::class.java) { Command.of(name, value) }
        }
        assertThrows(IllegalArgumentException::class.java) { Command.of("G") }
        assertThrows(IllegalArgumentException::class.java) { Command.of("PING", 1) }
        assertThrows(IllegalArgumentException::class.java) { Command.of("V") }
    }

    @Test fun protocolSectionEightAndBoundaries() {
        assertEquals(Message.Pong, Protocol.parse("PONG\r\n"))
        assertEquals(Message.Version("v2"), Protocol.parse("VER,v2"))
        assertEquals(Message.Version("future"), Protocol.parse("VER,future"))
        assertEquals(Message.Ok, Protocol.parse("OK"))
        assertEquals(Message.Ready, Protocol.parse("RDY"))
        assertEquals(Message.Done(42), Protocol.parse("DONE,42"))
        assertEquals(Message.Keys((62..73).toList()), Protocol.parse("KEYS,62,63,64,65,66,67,68,69,70,71,72,73"))
        assertEquals(Message.State(true,8,96), Protocol.parse("STATE,1,8,96"))
        assertEquals(Message.NoteOn(60,20,1534), Protocol.parse("K,60,20,1534"))
        assertEquals(Message.NoteOff(60,1820), Protocol.parse("KO,60,1820"))
        assertEquals(Message.NoteOn(127,0,16777215), Protocol.parse("K,127,0,16777215"))
        (1..6).forEach { assertEquals(Message.Error(it), Protocol.parse("ERR,$it")) }
    }

    @Test fun malformedAndUnknownMessagesAreIgnored() {
        listOf("", "MUSIC R=1", "FUTURE,1", "OK,1", "ERR,0", "ERR,7", "STATE,2,0,0",
            "STATE,1,0,-1", "STATE,1,0,65536", "K,128,20,1", "K,60,32,1", "KO,60,16777216",
            "K,60,20,99999999999999", "KEYS,60", "VER,", "PONG\nOK", "OK\u0000", "K,+60,1,0",
            "DONE,256", "VER," + "x".repeat(60)).forEach { assertNull(it, Protocol.parse(it)) }
    }

    @Test fun framingHandlesChunksCrlfOversizeAndRecovers() {
        val framer = LineFramer()
        val input = "\r\nPO\rNG\r\n" + "x".repeat(64) + "\nOK\n" + "\u0000bad\nSTATE,0,0,0\n"
        assertEquals(listOf("PONG", "OK", "STATE,0,0,0"), input.mapNotNull { framer.accept(it.code) })
        assertEquals(listOf("x".repeat(63)), ("x".repeat(63) + "\n").mapNotNull { framer.accept(it.code) })
    }

    @Test fun parameterCommandsAndValueReply() {
        assertEquals("BR,64\n", Command.of("BR",64).encode())
        assertEquals("WD,0\n", Command.of("WD",0).encode())
        assertEquals("PB,127\n", Command.of("PB",127).encode())
        assertEquals("FXB,1\n", Command.of("FXB",1).encode())
        assertEquals("GET,9\n", Command.of("GET",9).encode())
        assertThrows(IllegalArgumentException::class.java) { Command.of("BR",128) }
        assertThrows(IllegalArgumentException::class.java) { Command.of("FXB",2) }
        assertThrows(IllegalArgumentException::class.java) { Command.of("GET",11) }
        assertEquals(Message.Value(9,64,1), Protocol.parse("VAL,9,64,1"))
        assertEquals(Message.Value(0,6,2), Protocol.parse("VAL,0,6,2"))
        assertTrue(Command.of("GET",9).accepts(Message.Value(9,64,1)))
        assertFalse(Command.of("GET",9).accepts(Message.Value(8,64,1)))
    }
    @Test fun eachCommandExpectsItsOwnReply() {
        assertFalse(Command.of("PING").accepts(Message.Ok))
        assertFalse(Command.of("V",96).accepts(Message.State(true,8,96)))
        assertTrue(Command.of("VER").accepts(Message.Version("v2")))
    }
}

