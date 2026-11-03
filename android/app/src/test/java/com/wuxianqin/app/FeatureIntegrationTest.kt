package com.wuxianqin.app

import com.wuxianqin.app.features.FeatureController
import com.wuxianqin.app.features.FeatureTransport
import com.wuxianqin.app.features.FeatureProtocol
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.test.*
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class FeatureIntegrationTest {
    @Test fun oldPushesAndExtensionRepliesShareOneSerializedSession() = runTest {
        val input=Channel<String>(Channel.UNLIMITED)
        val writes=mutableListOf<String>()
        val messages=mutableListOf<Message>()
        val wire=object:LineTransport {
            override suspend fun readLine()=input.receiveCatching().getOrNull()
            override suspend fun writeLine(line:String) { writes+=line }
            override fun close() { input.close() }
        }
        val session=ProtocolSession(wire,backgroundScope,{messages+=it},{})
        session.start()
        val feature=async { session.execute(Command.of("XQ")) }
        val old=async { session.execute(Command.of("V",80)) }
        runCurrent();assertEquals(listOf("XQ\n"),writes)
        input.send("STATE,0,0,0");input.send("K,60,20,100");input.send("OK");runCurrent()
        assertFalse(feature.isCompleted)
        input.send("XGS,1,0,0,60,62,48,0,0,0,0,3");runCurrent()
        assertTrue((feature.await() as Message.Extension).reply is FeatureProtocol.Reply.Game)
        assertEquals(listOf("XQ\n","V,80\n"),writes)
        input.send("XOK");runCurrent();assertFalse(old.isCompleted)
        input.send("OK");runCurrent();assertEquals(Message.Ok,old.await())
        assertTrue(messages.any { it is Message.NoteOn });session.close()
    }
    @Test fun simulatorAcceptsRemoteAndDrumCommandsWithoutPhoneAudio() = runTest {
        val wire=SimulatedTransport(backgroundScope)
        val messages=mutableListOf<Message>()
        val session=ProtocolSession(wire,backgroundScope,{messages+=it},{})
        session.start()
        val task=async {
            for(command in listOf(Command.of("XM",1),Command.of("XN",0,60,96),Command.of("XN",0,60,0),
                Command.of("XA"),Command.of("XM",2),Command.of("XD",0,96))) {
                assertTrue(session.execute(command) is Message.Extension)
            }
        }
        runCurrent();task.await()
        assertTrue(messages.any { it is Message.NoteOn });assertTrue(messages.any { it is Message.NoteOff })
        session.close()
    }
    @Test fun exitCancelsStaleModeCallbackAndWaitsForPanicReply() = runTest {
        val writes=mutableListOf<String>()
        val replies=Channel<String>(Channel.UNLIMITED)
        val controller=FeatureController(object:FeatureTransport {
            override suspend fun exchange(asciiLine:String):String { writes+=asciiLine;return replies.receive() }
            override fun close() { replies.close() }
        },backgroundScope)
        controller.changeMode(1);runCurrent()
        val exit=async { controller.leaveAndWait() };runCurrent()
        replies.send("XOK");runCurrent()
        assertEquals(listOf("XA\n","XA\n"),writes)
        assertFalse(exit.isCompleted)
        replies.send("XOK");runCurrent();exit.await()
        assertEquals(0,controller.state.value.mode);controller.dispose()
    }
    @Test fun commandsAreRangeChecked() {
        assertTrue(runCatching { Command.of("XN",8,60,96) }.isFailure)
        assertTrue(runCatching { Command.of("XD",0,0) }.isFailure)
        assertEquals("XN,7,127,0\n",Command.of("XN",7,127,0).encode())
    }
}
