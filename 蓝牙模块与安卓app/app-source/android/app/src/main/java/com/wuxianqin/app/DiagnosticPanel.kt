package com.wuxianqin.app

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun DiagnosticPanel(state: AppState, vm: AppViewModel) {
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    var snapshot by rememberSaveable { mutableStateOf("") }
    val export=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        if(uri!=null) {
            val text=snapshot
            scope.launch {
                runCatching {
                    withContext(Dispatchers.IO) {
                        val stream=context.contentResolver.openOutputStream(uri,"wt") ?: error("无法打开导出文件")
                        stream.bufferedWriter(Charsets.UTF_8).use { it.write(text) }
                    }
                }.onSuccess { vm.notice("诊断记录已导出") }.onFailure { vm.notice("导出失败：${it.message}") }
            }
        }
    }
    Panel("连接检查结果") {
        if(state.diagnosticDemo) Text("以下是模拟检查结果，不代表真实蓝牙与硬件已通过。")
        Text("1. 蓝牙连接：${state.diagnosis.bluetooth.label}")
        Text("2. PING 应答：${state.diagnosis.ping.label}")
        Text("3. 版本读取：${state.diagnosis.version.label}")
        Text("最近读取的固件版本：${state.diagnosticVersion ?: "未读取"}")
        Text(state.diagnosis.detail)
        Text("记录最多保留 500 条，带时间戳，关闭进程后清空。导出包括最近多次连接记录，不包含设备地址。")
        OutlinedButton(onClick={snapshot=vm.diagnosticReport();export.launch("wuxianqin-diagnosis.txt")}) { Text("导出诊断与通信记录") }
        TextButton(onClick=vm::clearLogs) { Text("清空通信记录") }
    }
    Panel("设备参数（回读）") {
        if (state.deviceParams.isEmpty()) {
            Text("尚未读取。连接后会自动查询；旧固件不支持时会停用。")
        } else {
            (0..10).forEach { id ->
                val p = state.deviceParams[id]
                Text(if (p == null) "${paramName(id)}：未读取"
                     else "${paramName(id)}：${paramValue(id, p.value)} · 来源 ${sourceLabel(p.src)}")
            }
        }
        Text("回读的是控制仲裁后的有效设定值，不是音频平滑中的瞬时输出。",style=MaterialTheme.typography.bodySmall)
    }
}

private fun paramName(id: Int): String = when (id) {
    0 -> "音色"; 1 -> "音量"; 2 -> "八度"; 3 -> "效果类型"; 4 -> "颤音"
    5 -> "LED 指引"; 6 -> "测试模式"; 7 -> "亮度"; 8 -> "湿干"; 9 -> "弯音"; 10 -> "旁路"
    else -> "参数 $id"
}

private fun paramValue(id: Int, v: Int): String = when (id) {
    0 -> listOf("方波","三角波","木琴","钢琴","管风琴","灵活音色","测试音色","吉他").getOrElse(v) { "$v" }
    2 -> "${v - 2}"
    3 -> listOf("干声","延迟","混响","合唱").getOrElse(v) { "$v" }
    4, 5, 6, 10 -> if (v == 1) "开" else "关"
    else -> "$v"
}

private fun sourceLabel(src: Int): String = when (src) {
    0 -> "实体"; 1 -> "手机"; 2 -> "系统"; else -> "未知"
}
