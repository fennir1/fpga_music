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
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.math.roundToInt

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme(colorScheme = lightColorScheme(
                primary = Color(0xFF3956A8), secondary = Color(0xFF486477),
                background = Color(0xFFF6F7FB), surface = Color.White
            )) { InstrumentApp() }
        }
    }
}

@Composable
fun InstrumentApp(vm: AppViewModel = viewModel()) {
    val state by vm.state.collectAsStateWithLifecycle()
    var page by rememberSaveable { mutableIntStateOf(0) }
    val context = LocalContext.current
    fun hasPermission() = Build.VERSION.SDK_INT < 31 ||
        context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
    var permitted by remember { mutableStateOf(hasPermission()) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        permitted = granted
        if (granted) vm.refreshDevices() else vm.notice("未获得附近设备权限，可再次授权或到应用设置开启")
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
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
        Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)
            .padding(padding).verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text("无弦之琴", style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
            Text("让每一次触碰，都有回响", color = MaterialTheme.colorScheme.onSurfaceVariant)
            Panel("设备连接") {
                Text(when (state.link) {
                    Link.DISCONNECTED -> "未连接"
                    Link.CONNECTING -> "连接中…"
                    Link.CHECKING -> "正在确认设备…"
                    Link.READY -> if(state.demo) "模拟设备 · 不连接硬件" else "已连接 · ${state.device?.name}"
                }, style = MaterialTheme.typography.titleMedium)
                Text(state.notice, style = MaterialTheme.typography.bodyMedium)
                if (state.link == Link.CONNECTING || state.link == Link.CHECKING || state.busy)
                    LinearProgressIndicator(Modifier.fillMaxWidth())
            }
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
                    RemotePage(state, vm)
                    ScenePage(state, vm)
                    Panel("快捷场景 · 音色 1") {
                        Button(enabled=state.link==Link.READY && !state.busy,onClick={vm.scene(80,0)}) { Text("清爽：音量 80 · 干声") }
                        Button(enabled=state.link==Link.READY && !state.busy,onClick={vm.scene(96,2)}) { Text("空间：音量 96 · 混响") }
                    }
                }
                2 -> SongPage(state,vm)
                3 -> KeyPage(state,vm)
                4 -> RecordingPage(state,vm)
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
private fun RemotePage(state: AppState, vm: AppViewModel) {
    val send: (String,Int?) -> Unit = vm::send
    val enabled = state.link == Link.READY && !state.busy
    Panel("播放 · 板子实时回报") {
        val board = state.board
        if (board == null) Text("尚未收到播放状态") else {
            Text(if (board.running) "正在播放 · 曲目 ${board.song}" else "播放已停止", style = MaterialTheme.typography.titleLarge)
            Text("位置 ${board.tick} tick")
            if (state.clock - state.stateAt > 2000) Text("状态更新已暂停，显示的是最后一次回报", color = MaterialTheme.colorScheme.error)
        }
        Button(onClick = { send("X", null) }, enabled = enabled, modifier = Modifier.fillMaxWidth(),
            colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error)) { Text("停止播放") }
        ChoiceRow("选择内置曲目", listOf(0 to "茉莉花", 1 to "小星星", 2 to "卡农", 3 to "致爱丽丝", 4 to "出埃及记", 5 to "土耳其进行曲"), null, enabled) { send("S", it) }
        OutlinedButton(onClick = { send("S", 8) }, enabled = enabled) { Text("播放下载槽") }
        Text("下载槽需预先写入曲谱；空槽会提示错误。", style = MaterialTheme.typography.bodySmall)
    }
    Text("以下显示本次连接中设备已接受的手机设置；板上按键改动暂不会同步到这里。",
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    Panel("音色") {
        ChoiceRow("选择音色", (0..5).map { it to "音色 ${it + 1}" }, state.confirmed["T"], enabled) { send("T", it) }
        Text("吉他音色 7：未接通发声通路时会静音。收到 OK 也不能证明接线完成。", style=MaterialTheme.typography.bodySmall)
        Row {
            Checkbox(checked=state.guitarReady,onCheckedChange=vm::setGuitarReady,enabled=enabled)
            Text(if(state.demo) "模拟体验吉他入口（无声音）" else "我已确认本次固件接通吉他发声通路")
        }
        FilterChip(selected=state.confirmed["T"]==7,enabled=enabled && state.guitarReady,
            onClick={send("T",7)},label={Text("吉他 · 物理建模")})
    }
    Panel("音量与音域") {
        val confirmed = state.confirmed["V"]
        var volume by remember(confirmed, state.link) { mutableFloatStateOf((confirmed ?: 64).toFloat()) }
        Text("音量草稿 ${volume.roundToInt()} / 127 · 已接受：${confirmed?.toString() ?: "未知"}")
        Slider(value = volume, onValueChange = { volume = it }, valueRange = 0f..127f, steps = 126,
            enabled = enabled, onValueChangeFinished = { send("V", volume.roundToInt()) })
        Text("拖动后松手发送", style = MaterialTheme.typography.bodySmall)
        ChoiceRow("八度偏移", (-2..2).map { it to if (it > 0) "+$it" else "$it" }, state.confirmed["O"], enabled) { send("O", it) }
    }
    Panel("效果与演奏") {
        ChoiceRow("效果器", listOf(0 to "干声", 1 to "延迟", 2 to "混响", 3 to "合唱"), state.confirmed["F"], enabled) { send("F", it) }
        listOf("B" to "颤音", "L" to "LED 演奏指引", "M" to "测试模式").forEach { (command, label) ->
            ChoiceRow(label, listOf(0 to "关闭", 1 to "开启"), state.confirmed[command], enabled) { send(command, it) }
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

@Composable
private fun ChoiceRow(label: String, options: List<Pair<Int, String>>, selected: Int?, enabled: Boolean, choose: (Int) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(label, style = MaterialTheme.typography.labelLarge)
        options.chunked(2).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                row.forEach { (value, text) ->
                    FilterChip(selected = selected == value, onClick = { choose(value) }, enabled = enabled,
                        label = { Text(text) }, modifier = Modifier.weight(1f))
                }
                if (row.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

