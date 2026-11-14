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
}
