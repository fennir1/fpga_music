package com.wuxianqin.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.wuxianqin.app.ui.InstrumentTheme
import com.wuxianqin.app.ui.RemoteConsole
import com.wuxianqin.app.ui.KeymapPage
import com.wuxianqin.app.features.PianoPerformanceHost

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            InstrumentTheme { PianoPerformanceHost { InstrumentApp() } }
        }
    }
}

@Composable
fun InstrumentApp(vm: AppViewModel = viewModel()) {
    val state by vm.state.collectAsStateWithLifecycle()
    var page by rememberSaveable { mutableIntStateOf(0) }
    val pageState = rememberSaveableStateHolder()
    val context = LocalContext.current
    fun hasPermission() = Build.VERSION.SDK_INT < 31 ||
        context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
    var permitted by remember { mutableStateOf(hasPermission()) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        permitted = granted
        if (granted) vm.refreshDevices() else vm.notice("未获得附近设备权限，可再次授权或到应用设置开启")
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle, page, state.link) {
        fun updatePolling() = vm.setParamPolling(page == 1 && state.link == Link.READY &&
            lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
        val observer = LifecycleEventObserver { _, _ -> updatePolling() }
        lifecycle.addObserver(observer)
        updatePolling()
        onDispose { lifecycle.removeObserver(observer); vm.setParamPolling(false) }
    }
    DisposableEffect(lifecycle,state.demo) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) vm.leavePerformance()
            if (event == Lifecycle.Event.ON_RESUME) {
                permitted = hasPermission()
                if (!state.demo) { if (permitted) vm.refreshDevices() else vm.disconnect("请授予附近设备权限") }
            }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    fun openSettings(action: String) {
        runCatching { context.startActivity(Intent(action).apply {
            if (action == Settings.ACTION_APPLICATION_DETAILS_SETTINGS) data = Uri.parse("package:${context.packageName}")
        }) }.onFailure { vm.notice("无法打开系统设置，请手动进入") }
    }
    Scaffold(
        bottomBar = {
            NavigationBar {
                listOf("连接", "遥控", "曲谱", "键位", "录音", "演奏").forEachIndexed { index, title ->
                    NavigationBarItem(selected = page == index, onClick = { if(page==5 && index!=5) vm.leavePerformance(); page = index },
                        icon = { Text(listOf("◉","♫","≡","♯","●","▦")[index]) }, label = { Text(title) })
                }
            }
        }
    ) { padding ->
        val pageScroll = key(page) { rememberScrollState() }
        Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)
            .padding(padding).then(if (page == 1) Modifier else Modifier.verticalScroll(pageScroll)).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(listOf("连接", "遥控", "曲谱", "键位", "录音", "演奏")[page],
                    style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Medium)
                Text(when (state.link) {
                    Link.DISCONNECTED -> "未连接"
                    Link.CONNECTING -> "连接中…"
                    Link.CHECKING -> "正在确认设备…"
                    Link.READY -> if(state.demo) "模拟设备 · 不连接硬件" else "已连接 · ${state.device?.name}"
                }, style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f).padding(start = 12.dp))
            }
            Text(state.notice, style = MaterialTheme.typography.bodySmall)
            if (state.link == Link.CONNECTING || state.link == Link.CHECKING || state.busy)
                LinearProgressIndicator(Modifier.fillMaxWidth())
            if(state.demo) Text("模拟模式 · 无真实蓝牙通信 · 无声音", color=MaterialTheme.colorScheme.error)
            if (page == 0) {
                DiagnosticPanel(state,vm)
                Panel("无板体验") {
                    Text("检查下载、键位和录音流程。模拟结果不代表 FPGA 已通过测试，也不会播放音频。")
                    OutlinedButton(onClick=vm::connectDemo,enabled=state.link==Link.DISCONNECTED) { Text("连接模拟设备") }
                }
                Panel("连接你的琴") {
                    Text("先在手机系统设置中配对 HC-05，然后在这里选择设备。")
                    OutlinedButton(onClick = { openSettings(Settings.ACTION_BLUETOOTH_SETTINGS) }) { Text("打开蓝牙设置") }
                    if (!permitted) {
                        Button(onClick = {
                            if (Build.VERSION.SDK_INT >= 31) permission.launch(Manifest.permission.BLUETOOTH_CONNECT)
                        }) { Text("授予附近设备权限") }
                        TextButton(onClick = { openSettings(Settings.ACTION_APPLICATION_DETAILS_SETTINGS) }) { Text("打开应用权限设置") }
                    } else {
                        TextButton(onClick = vm::refreshDevices) { Text("刷新已配对设备") }
                        if (state.devices.isEmpty()) Text("暂无已配对设备")
                        state.devices.forEach { device ->
                            OutlinedButton(onClick = { vm.connect(device) },
                                enabled = state.link == Link.DISCONNECTED, modifier = Modifier.fillMaxWidth()) {
                                Column(Modifier.fillMaxWidth()) { Text(device.name); Text(device.address, style = MaterialTheme.typography.bodySmall) }
                            }
                        }
                    }
                    if (state.link != Link.DISCONNECTED)
                        OutlinedButton(onClick = { vm.disconnect() }) { Text("断开连接") }
                    else state.device?.let { device ->
                        if (permitted) Button(onClick = { vm.connect(device) }) { Text("重连 ${device.name}") }
                    }
                }
                Panel("连接诊断") {
                    Text("固件版本：${state.version ?: "尚未读取"}")
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(enabled = state.link == Link.READY && !state.busy, onClick = { vm.send("PING") }) { Text("测试连接") }
                        OutlinedButton(enabled = state.link == Link.READY && !state.busy, onClick = { vm.send("VER") }) { Text("读取版本") }
                    }
                    Text("断开连接不会停止板子播放。需要停音时，请先到遥控页点停止。", style = MaterialTheme.typography.bodySmall)
                }
                var showLog by rememberSaveable { mutableStateOf(false) }
                TextButton(onClick = { showLog = !showLog }) { Text(if (showLog) "收起通信记录" else "查看通信记录") }
                if (showLog) Panel("最近通信") {
                    Text(state.logs.takeLast(25).joinToString("\n").ifEmpty { "暂无记录" }, style = MaterialTheme.typography.bodySmall)
                }
            } else when(page) {
                1 -> {
                    RemoteConsole(state, vm, goToScores = { page = 2 }, modifier = Modifier.weight(1f))
                }
                2 -> pageState.SaveableStateProvider("scores") { SongPage(state,vm) }
                3 -> pageState.SaveableStateProvider("keymap") { KeymapPage(state,vm) }
                4 -> pageState.SaveableStateProvider("recordings") { RecordingPage(state,vm) }
                5 -> {
                    val features=state.features
                    if(features!=null && state.link==Link.READY) com.wuxianqin.app.features.FeaturePages(features)
                    else Panel("演奏") { Text("连接新版整机固件后，可使用手机琴键、鼓垫和跟弹游戏。旧测试固件仍可在连接页检查链路。") }
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

@Composable
internal fun Panel(title: String, content: @Composable ColumnScope.() -> Unit) {
    Card(Modifier.fillMaxWidth(), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            content()
        }
    }
}

