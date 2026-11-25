package com.wuxianqin.app.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.wuxianqin.app.*
import kotlin.math.roundToInt

internal val Timbres = listOf(0 to "方波", 1 to "三角波", 2 to "木琴", 3 to "钢琴", 4 to "管风琴", 5 to "灵活音色")
private val Songs = listOf(0 to "茉莉花", 1 to "小星星", 2 to "卡农", 3 to "致爱丽丝", 4 to "出埃及记", 5 to "土耳其进行曲")

/** Parameter commands are enabled only after that device parameter has been read successfully. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RemoteConsole(state: AppState, vm: AppViewModel, goToScores: () -> Unit, modifier: Modifier = Modifier) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var scenes by remember { mutableStateOf(false) }
    var advanced by remember { mutableStateOf(false) }
    var guitar by remember { mutableStateOf(false) }
    var refreshAfterWrite by remember { mutableStateOf(false) }
    val enabled = state.link == Link.READY && !state.busy && !state.recording
    val testMode = state.reading(6, "M").value == 1
    val performanceEnabled = enabled && !testMode
    val timbre = state.reading(0, "T")
    val effect = state.reading(3, "F")
    // F also changes bypass; M can override several values. Refresh the dependent readbacks once.
    fun sendAndRefresh(command: String, value: Int) {
        refreshAfterWrite = true
        vm.send(command, value)
    }
    LaunchedEffect(refreshAfterWrite, state.busy) {
        if (refreshAfterWrite && !state.busy) {
            refreshAfterWrite = false
            if (state.link == Link.READY) vm.refreshParams()
        }
    }
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(if (state.deviceParams.isEmpty()) "尚无参数回读 · 保留手机确认值" else "显示最后回读 · 实体改动会延迟刷新",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
            TextButton(onClick = vm::refreshParams, enabled = enabled) { Text("刷新") }
        }
        if (testMode) Text("测试模式已锁定演奏参数；音量和 LED 仍可调整。", style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.primary)
        TabRow(selectedTabIndex = tab, containerColor = MaterialTheme.colorScheme.background) {
            listOf("演奏控制", "音色效果", "曲目场景").forEachIndexed { index, label ->
                Tab(selected = tab == index, onClick = { tab = index }, text = { Text(label) })
            }
        }
        key(tab) {
        Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(22.dp)) {
        when (tab) {
            0 -> {
                ConsoleSection("主音量") {
                    ParameterSlider(state, vm, 1, "V", enabled, initial = 96)
                }
                HorizontalDivider()
                ConsoleSection("实体琴八度") {
                    ConsoleChoices((-2..2).map { it to if (it > 0) "+$it" else "$it" },
                        state.reading(2, "O", -2).value, performanceEnabled, columns = 5) { vm.send("O", it) }
                    ParameterCaption(state.reading(2, "O", -2))
                }
                HorizontalDivider()
                ConsoleSection("弯音") {
                    val supported = state.deviceParams.containsKey(9)
                    ParameterSlider(state, vm, 9, "PB", performanceEnabled && supported, initial = 64)
                    OutlinedButton(onClick = { vm.send("PB", 64) }, enabled = performanceEnabled && supported,
                        modifier = Modifier.fillMaxWidth()) { Text("弯音回中 · 64") }
                    Text(if (supported) "中心 64，沿用实体滑杆约 ±2 半音范围。" else "连接支持参数回读的新固件后开放手机弯音。",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                HorizontalDivider()
                Column {
                    SettingSwitch("颤音", state.reading(4, "B").value, performanceEnabled) { vm.send("B", it) }
                    ParameterCaption(state.reading(4, "B"))
                    SettingSwitch("LED 演奏指引", state.reading(5, "L").value, enabled) { vm.send("L", it) }
                    ParameterCaption(state.reading(5, "L"))
                }
                OutlinedButton(onClick = { advanced = true }, modifier = Modifier.fillMaxWidth()) {
                    Text("高级控制 · 测试模式")
                }
            }
            1 -> {
                ConsoleSection("音色") {
                    ConsoleChoices(Timbres, timbre.value, performanceEnabled) { vm.send("T", it) }
                    if (timbre.value == 6) Text("测试音色 · 32 分音验证", color = MaterialTheme.colorScheme.primary)
                    ParameterCaption(timbre)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        FilterChip(selected = timbre.value == 7,
                            enabled = performanceEnabled && state.guitarReady, onClick = { vm.send("T", 7) },
                            label = { Text("吉他 · 物理建模") }, modifier = Modifier.weight(1f))
                        TextButton(onClick = { guitar = true }) { Text("接入确认") }
                    }
                }
                HorizontalDivider()
                ConsoleSection("效果器") {
                    ConsoleChoices(listOf(1 to "延迟", 2 to "混响", 3 to "合唱"),
                        effect.value, performanceEnabled, columns = 3) { sendAndRefresh("F", it) }
                    ParameterCaption(effect)
                    OutlinedButton(onClick = { sendAndRefresh("F", 0) }, enabled = performanceEnabled,
                        modifier = Modifier.fillMaxWidth()) { Text("切到干声") }
                    val bypass = state.reading(10, "FXB")
                    SettingSwitch("效果旁路 · 保留已选效果", bypass.value,
                        performanceEnabled && state.deviceParams.containsKey(10)) { vm.send("FXB", it) }
                    ParameterCaption(bypass)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                        ParameterDial("音色亮度", state, vm, 7, "BR",
                            performanceEnabled && state.deviceParams.containsKey(7) && timbre.value == 5, Modifier.weight(1f))
                        ParameterDial("湿干比例", state, vm, 8, "WD",
                            performanceEnabled && state.deviceParams.containsKey(8), Modifier.weight(1f))
                    }
                    Text("亮度仅用于灵活音色。手机设置后，实体滑杆移动超过接管阈值会重新接管。",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    if (!state.deviceParams.containsKey(7) || !state.deviceParams.containsKey(8))
                        Text("未读到新参数的控件暂不可用，请确认固件支持或点击刷新。",
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            2 -> {
                ConsoleSection("自动播放") {
                    val board = state.board
                    Text(when {
                        board == null -> "尚未收到设备播放状态"
                        board.running -> "正在播放 · ${if (board.song == 8) "下载曲" else Songs.find { it.first == board.song }?.second ?: "曲目 ${board.song}"}"
                        else -> "播放已停止"
                    }, style = MaterialTheme.typography.titleMedium)
                    if (board != null && state.clock - state.stateAt > 2000)
                        Text("显示的是最后一次回报，状态更新已暂停。", color = MaterialTheme.colorScheme.error,
                            style = MaterialTheme.typography.bodySmall)
                    ConsoleChoices(Songs, board?.song, performanceEnabled, columns = 2) { vm.send("S", it) }
                    Button(onClick = { vm.send("X") }, enabled = enabled, modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.errorContainer,
                            contentColor = MaterialTheme.colorScheme.onErrorContainer)) { Text("停止播放") }
                }
                HorizontalDivider()
                ConsoleSection("下载曲") {
                    Text(state.downloadedSong?.let { "本次发送：${it.name}" } ?: "本次连接尚未发送曲谱")
                    OutlinedButton(onClick = { vm.send("S", 8) }, enabled = performanceEnabled,
                        modifier = Modifier.fillMaxWidth()) { Text("播放下载曲") }
                    Text("使用琴上的单个下载槽；设备未就绪时会报告错误。",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    TextButton(onClick = goToScores) { Text("前往曲谱页 →") }
                }
                HorizontalDivider()
                ConsoleSection("快捷场景") {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { vm.scene(80, 0) }, enabled = performanceEnabled, modifier = Modifier.weight(1f)) { Text("清爽") }
                        OutlinedButton(onClick = { vm.scene(96, 2) }, enabled = performanceEnabled, modifier = Modifier.weight(1f)) { Text("空间") }
                    }
                    TextButton(onClick = { scenes = true }) { Text("我的场景 · ${state.scenes.size} 份 →") }
                }
            }
        }
        Spacer(Modifier.height(12.dp))
        }
        }
    }
    if (scenes) ModalBottomSheet(onDismissRequest = { scenes = false }) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text("我的场景", style = MaterialTheme.typography.titleLarge)
            ScenePage(state, vm)
            Spacer(Modifier.height(24.dp))
        }
    }
    if (advanced) AlertDialog(onDismissRequest = { advanced = false }, title = { Text("高级控制") },
        text = { Column {
            Text("测试模式会改变演奏行为，用于频谱和音源验证。")
            SettingSwitch("测试模式", state.reading(6, "M").value, enabled) { sendAndRefresh("M", it) }
            ParameterCaption(state.reading(6, "M"))
        } }, confirmButton = { TextButton(onClick = { advanced = false }) { Text("完成") } })
    if (guitar) AlertDialog(onDismissRequest = { guitar = false }, title = { Text("吉他发声通路") },
        text = { Column {
            Text("收到命令确认不代表固件已经接通吉他音源。请以实际发声验证为准。")
            Row(verticalAlignment = Alignment.CenterVertically) {
                Checkbox(checked = state.guitarReady, onCheckedChange = vm::setGuitarReady, enabled = enabled)
                Text(if (state.demo) "启用模拟入口（无声音）" else "我已确认本次固件可正常发声")
            }
        } }, confirmButton = { TextButton(onClick = { guitar = false }) { Text("完成") } })
}

@Composable
private fun ParameterCaption(reading: ParameterReading) {
    Text(reading.caption, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun ParameterDial(label: String, state: AppState, vm: AppViewModel, id: Int, command: String,
                          enabled: Boolean, modifier: Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(label, style = MaterialTheme.typography.labelLarge)
        ParameterSlider(state, vm, id, command, enabled, initial = if (id == 7) 96 else 64, dial = true)
    }
}

@Composable
private fun ParameterSlider(state: AppState, vm: AppViewModel, id: Int, command: String, enabled: Boolean,
                            initial: Int, dial: Boolean = false) {
    val reading = state.reading(id, command)
    var value by remember(state.link) { mutableFloatStateOf((reading.value ?: initial).toFloat()) }
    var dragging by remember { mutableStateOf(false) }
    LaunchedEffect(reading.value, dragging, state.busy) {
        if (!dragging && !state.busy) reading.value?.let { value = it.toFloat() }
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (dial) {
            val line = MaterialTheme.colorScheme.outline
            val accent = if (enabled) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
            Box(Modifier.size(82.dp).align(Alignment.CenterHorizontally).semantics {
                contentDescription = "$command，${reading.caption}，${reading.value ?: "未知"}"
            }, contentAlignment = Alignment.Center) {
                Canvas(Modifier.fillMaxSize()) {
                    val topLeft = Offset(6.dp.toPx(), 6.dp.toPx())
                    val bounds = Size(size.width - 12.dp.toPx(), size.height - 12.dp.toPx())
                    drawArc(line, 135f, 270f, false, topLeft = topLeft, size = bounds, style = Stroke(5.dp.toPx()))
                    if (reading.value != null || dragging) drawArc(accent, 135f, 270f * value.coerceIn(0f, 127f) / 127f,
                        false, topLeft = topLeft, size = bounds, style = Stroke(5.dp.toPx()))
                }
                Text(if (dragging) value.roundToInt().toString() else reading.value?.toString() ?: "—",
                    style = MaterialTheme.typography.titleLarge, color = accent)
            }
        } else Text("${if (reading.fromDevice) "琴上回读" else "手机已确认"} ${reading.value ?: "—"} / 127",
            style = MaterialTheme.typography.titleLarge)
        Slider(value = value.coerceIn(0f, 127f), onValueChange = { dragging = true; value = it },
            valueRange = 0f..127f, steps = 126, enabled = enabled,
            onValueChangeFinished = {
                if (enabled) vm.send(command, value.roundToInt())
                dragging = false
            })
        if (dragging || (state.busy && value.roundToInt() != reading.value))
            Text("待发送 ${value.roundToInt()}", style = MaterialTheme.typography.labelMedium)
        ParameterCaption(reading)
    }
}
