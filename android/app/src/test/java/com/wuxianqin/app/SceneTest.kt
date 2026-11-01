package com.wuxianqin.app

import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test

class SceneTest {
    private val scene=SavedScene("test-id","五声即兴",0,96,0,2,0,listOf(60,62,64,67,69,72,74,76,79,81,84,86))
    @Test fun archiveRoundTripsAndRejectsCorruption() {
        assertEquals(listOf(scene),SceneArchive.decode(SceneArchive.encode(listOf(scene))))
        assertEquals(emptyList<SavedScene>(),SceneArchive.decode(SceneArchive.encode(emptyList())))
        assertTrue(runCatching { SceneArchive.decode("SCENES,2") }.isFailure)
        assertTrue(runCatching { SceneArchive.encode(listOf(scene,scene)) }.isFailure)
        assertTrue(runCatching { scene.copy(keys=listOf(60)).validate() }.isFailure)
        assertTrue(runCatching { scene.copy(name="bad\nname").validate() }.isFailure)
        assertTrue(runCatching { scene.copy(timbre=6).validate() }.isFailure)
    }
    @Test fun sceneAppliesThroughSimulatorAndChecksEveryKey() = runTest {
        val wire=SimulatedTransport(backgroundScope)
        val session=ProtocolSession(wire,backgroundScope,{},{})
        session.start()
        var done=0
        applySceneSteps(scene,{session.execute(it)}) { n,_,_->done=n }
        assertEquals(21,done)
        assertEquals(Message.Keys(scene.keys),session.execute(Command.of("KEY?")))
        session.close()
    }
    @Test fun rejectionStopsRemainingCommandsAndReportsPartialState() = runTest {
        val sent=mutableListOf<Command>()
        val failure=runCatching {
            applySceneSteps(scene,{ command ->
                sent+=command
                if(command.name=="F") throw BoardException(1)
                Message.Ok
            }) { _,_,_-> }
        }.exceptionOrNull()
        assertEquals(listOf("X","L","M","T","V","O","F"),sent.map { it.name })
        assertTrue(failure?.message?.contains("6/21")==true)
        assertTrue(failure?.message?.contains("效果器")==true)
    }
    @Test fun mismatchedReadbackNeverReportsCompletion() = runTest {
        var done=0
        val failure=runCatching {
            applySceneSteps(scene,{if(it.name=="KEY?") Message.Keys((60..71).toList()) else Message.Ok}) { n,_,_->done=n }
        }.exceptionOrNull()
        assertNotNull(failure)
        assertEquals(20,done)
    }
    @Test fun disconnectionDuringKeyWriteStopsImmediately() = runTest {
        var writes=0
        val failure=runCatching {
            applySceneSteps(scene,{
                writes++
                if(it.name=="KEY" && it.args[0]==3) throw java.io.IOException("连接断开")
                Message.Ok
            }) { _,_,_-> }
        }.exceptionOrNull()
        assertEquals(12,writes)
        assertTrue(failure?.message?.contains("键位 4")==true)
    }
}
