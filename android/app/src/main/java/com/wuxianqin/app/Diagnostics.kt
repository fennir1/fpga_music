package com.wuxianqin.app

enum class CheckResult(val label: String) { WAITING("未检查"), RUNNING("进行中"), PASSED("通过"), FAILED("失败") }
data class ConnectionDiagnosis(val bluetooth: CheckResult=CheckResult.WAITING,
    val ping: CheckResult=CheckResult.WAITING, val version: CheckResult=CheckResult.WAITING,
    val detail: String="连接后逐项检查；模拟模式不验证硬件") {
    fun failed(reason: String): ConnectionDiagnosis = when {
        bluetooth==CheckResult.RUNNING -> copy(bluetooth=CheckResult.FAILED,detail="蓝牙连接未完成。检查供电、配对，以及其他串口 App 是否占用连接。原因：$reason")
        ping==CheckResult.RUNNING -> copy(ping=CheckResult.FAILED,detail="蓝牙已连接，但未完成 PING 应答。检查 FPGA 是否烧录协议固件、串口接线和 115200 波特率；回环程序不能完成握手。原因：$reason")
        version==CheckResult.RUNNING -> copy(version=CheckResult.FAILED,detail="PING 已通过，但版本读取未完成。检查固件是否支持 VER。原因：$reason")
        else -> copy(detail=reason)
    }
}

object DiagnosticReport {
    fun render(time: String, demo: Boolean, diagnosis: ConnectionDiagnosis, version: String?, logs: List<String>): String =
        "无弦之琴 0.5 连接诊断\n导出时间：$time\n模式：${if(demo) "模拟设备（不代表硬件验证）" else "真实设备"}\n" +
        "蓝牙连接：${diagnosis.bluetooth.label}\nPING 应答：${diagnosis.ping.label}\n版本读取：${diagnosis.version.label}\n" +
        "固件版本：${version ?: "未读取"}\n${diagnosis.detail}\n\n最近通信记录（最多 500 条；重启后清空）\n" + logs.joinToString("\n")
}
