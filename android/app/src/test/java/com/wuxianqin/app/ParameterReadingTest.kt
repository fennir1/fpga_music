package com.wuxianqin.app

import com.wuxianqin.app.ui.parameterReading
import org.junit.Assert.*
import org.junit.Test

class ParameterReadingTest {
    @Test fun deviceReadbackWinsOverOldPhoneAcknowledgement() {
        val reading = parameterReading(DeviceParam(80, 0), 96)
        assertEquals(80, reading.value)
        assertTrue(reading.fromDevice)
        assertTrue(reading.caption.contains("实体"))
    }

    @Test fun fallbackAcknowledgementIsNeverLabelledAsReadback() {
        val reading = parameterReading(null, 96)
        assertEquals(96, reading.value)
        assertFalse(reading.fromDevice)
        assertTrue(reading.caption.contains("尚无设备回读"))
    }

    @Test fun unknownDoesNotInventZeroOrSource() {
        assertNull(parameterReading(null, null).value)
        assertFalse(parameterReading(null, null).fromDevice)
    }

    @Test fun octaveOffsetIsAppliedOnlyToWireReadback() {
        assertEquals(-2, parameterReading(DeviceParam(0, 0), null, -2).value)
        assertEquals(2, parameterReading(DeviceParam(4, 1), null, -2).value)
        assertEquals(-1, parameterReading(null, -1, -2).value)
    }

    @Test fun forcedTestTimbreSixKeepsSystemSource() {
        val reading = parameterReading(DeviceParam(6, 2), 3)
        assertEquals(6, reading.value)
        assertTrue(reading.caption.contains("系统"))
    }
}
