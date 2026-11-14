package com.wuxianqin.app

import org.junit.Assert.*
import org.junit.Test

class DiagnosticsTest {
    @Test fun identifiesEachFailedStageWithoutLosingPreviousSuccess() {
        val bt=ConnectionDiagnosis(bluetooth=CheckResult.RUNNING).failed("超时")
        assertEquals(CheckResult.FAILED,bt.bluetooth)
        assertEquals(CheckResult.WAITING,bt.ping)
        val ping=ConnectionDiagnosis(bluetooth=CheckResult.PASSED,ping=CheckResult.RUNNING).failed("超时")
        assertEquals(CheckResult.PASSED,ping.bluetooth)
        assertEquals(CheckResult.FAILED,ping.ping)
        assertTrue(ping.detail.contains("烧录"))
        val version=ConnectionDiagnosis(bluetooth=CheckResult.PASSED,ping=CheckResult.PASSED,version=CheckResult.RUNNING).failed("断线")
        assertEquals(CheckResult.PASSED,version.ping)
        assertEquals(CheckResult.FAILED,version.version)
    }
    @Test fun exportRetainsFailedHandshakeAndLabelsSimulation() {
        val diagnosis=ConnectionDiagnosis(bluetooth=CheckResult.PASSED,ping=CheckResult.RUNNING).failed("超时")
        val report=DiagnosticReport.render("2026-11-01",true,diagnosis,null,listOf("12:00:00 → PING"))
        assertTrue(report.contains("模拟设备（不代表硬件验证）"))
        assertTrue(report.contains("PING 应答：失败"))
        assertTrue(report.contains("12:00:00 → PING"))
    }
}
