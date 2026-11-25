package com.wuxianqin.app

import com.wuxianqin.app.features.FeatureController
import com.wuxianqin.app.features.FeatureTransport
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.*
import org.junit.Assert.*
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class RemotePianoControllerTest {
    private class Wire : FeatureTransport {
        val writes = mutableListOf<String>()
        override suspend fun exchange(asciiLine: String): String { writes += asciiLine; return "XOK" }
        override fun close() = Unit
    }

    @Test fun octavesAndDuplicatePitchesOwnIndependentHandlesAtFixedVelocity() = runTest {
        val wire = Wire()
        val controller = FeatureController(wire, backgroundScope)
        controller.changeMode(1); runCurrent()
        val low = controller.pressFree(60)!!
        val high = controller.pressFree(72)!!
        val duplicate = controller.pressFree(60)!!
        assertEquals(3, setOf(low, high, duplicate).size)
        controller.release(low); runCurrent()
        assertTrue(wire.writes.contains("XN,$low,60,0\n"))
        assertFalse(wire.writes.contains("XN,$high,72,0\n"))
        assertFalse(wire.writes.contains("XN,$duplicate,60,0\n"))
        assertTrue(wire.writes.contains("XN,$high,72,96\n"))
        controller.releaseAllNotes(); runCurrent()
        assertTrue(wire.writes.contains("XN,$high,72,0\n"))
        assertTrue(wire.writes.contains("XN,$duplicate,60,0\n"))
        assertEquals(1, controller.state.value.mode)
        controller.dispose()
    }

    @Test fun fullBankDoesNotStealAndAReleasedHandleCanBeReused() = runTest {
        val wire = Wire()
        val controller = FeatureController(wire, backgroundScope)
        assertNull(controller.pressFree(60))
        controller.changeMode(1); runCurrent()
        val slots = (48..55).map { controller.pressFree(it)!! }
        assertEquals((0..7).toList(), slots)
        assertNull(controller.pressFree(90))
        controller.release(slots[3])
        assertEquals(slots[3], controller.pressFree(90))
        runCurrent()
        val release = wire.writes.indexOf("XN,3,51,0\n")
        val reuse = wire.writes.indexOf("XN,3,90,96\n")
        assertTrue(release >= 0 && reuse > release)
        controller.dispose()
    }

    @Test fun leavingPerformanceClearsHandlesAndRejectsFurtherTouches() = runTest {
        val wire = Wire()
        val controller = FeatureController(wire, backgroundScope)
        controller.changeMode(1); runCurrent()
        controller.pressFree(60); runCurrent()
        controller.leavePerformance(); runCurrent()
        assertEquals(0, controller.state.value.mode)
        assertEquals("XA\n", wire.writes.last())
        assertNull(controller.pressFree(64))
        controller.changeMode(1); runCurrent()
        assertEquals(0, controller.pressFree(64))
        controller.dispose()
    }
}
