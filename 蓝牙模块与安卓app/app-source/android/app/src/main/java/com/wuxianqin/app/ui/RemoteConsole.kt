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

/** Existing protocol only. New expression controls stay visibly unavailable until firmware support exists. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RemoteConsole(state: AppState, vm: AppViewModel, goToScores: () -> Unit, modifier: Modifier = Modifier) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var scenes by remember { mutableStateOf(false) }
    var advanced by remember { mutableStateOf(false) }
    var guitar by remember { mutableStateOf(false) }
    val enabled = state.link == Link.READY && !state.busy
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("手机已确认的设置 · 板上按键改动暂不会同步", style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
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
                    val accepted = state.confirmed["V"]
                    var draft by remember(accepted, state.link) { mutableFloatStateOf((accepted ?: 96).toFloat()) }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("待发送 ${draft.roundToInt()} / 127", style = MaterialTheme.typography.titleLarge)
                        Text("已接受 ${accepted ?: "未知"}", style = MaterialTheme.typography.bodySmall)
                    }
                    Slider(value = draft, onValueChange = { draft = it }, valueRange = 0f..127f,
                        steps = 126, enabled = enabled,
                        onValueChangeFinished = { if (enabled) vm.send("V", draft.roundToInt()) })
                }
                HorizontalDivider()
                ConsoleSection("实体琴八度") {
                    ConsoleChoices((-2..2).map { it to if (it > 0) "+$it" else "$it" },
                        state.confirmed["O"], enabled, columns = 5) { vm.send("O", it) }
                    if (state.confirmed["O"] == null) Text("尚未设置；不影响手机键盘选择的绝对音域。",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                HorizontalDivider()
                ConsoleSection("弯音") {
                    Slider(value = .5f, onValueChange = {}, enabled = false)
                    Text("手机调节待固件接入，请使用实体滑杆。", style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                HorizontalDivider()
                Column {
                    SettingSwitch("颤音", state.confirmed["B"], enabled) { vm.send("B", it) }
                    SettingSwitch("LED 演奏指引", state.confirmed["L"], enabled) { vm.send("L", it) }
                }
                OutlinedButton(onClick = { advanced = true }, modifier = Modifier.fillMaxWidth()) {
                    Text("高级控制 · 测试模式")
                }
            }
            1 -> {
                ConsoleSection("音色") {
                    ConsoleChoices(Timbres, state.confirmed["T"], enabled) { vm.send("T", it) }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        FilterChip(selected = state.confirmed["T"] == 7,
                            enabled = enabled && state.guitarReady, onClick = { vm.send("T", 7) },
                            label = { Text("吉他 · 物理建模") }, modifier = Modifier.weight(1f))
                        TextButton(onClick = { guitar = true }) { Text("接入确认") }
                    }
                }
                HorizontalDivider()
                ConsoleSection("效果器") {
                    ConsoleChoices(listOf(0 to "干声", 1 to "延迟", 2 to "混响", 3 to "合唱"),
                        state.confirmed["F"], enabled, columns = 4) { vm.send("F", it) }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                        UnavailableDial("音色亮度", "灵活音色专用", Modifier.weight(1f))
                        UnavailableDial("湿干比例", "干声与效果声", Modifier.weight(1f))
                    }
                    Text("亮度、湿干比例和旁路尚未开放手机控制，请使用实体面板。",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    SettingSwitch("效果旁路", null, false) {}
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
                    ConsoleChoices(Songs, board?.song, enabled, columns = 2) { vm.send("S", it) }
                    Button(onClick = { vm.send("X") }, enabled = enabled, modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.errorContainer,
                            contentColor = MaterialTheme.colorScheme.onErrorContainer)) { Text("停止播放") }
                }
                HorizontalDivider()
                ConsoleSection("下载曲") {
                    Text(state.downloadedSong?.let { "本次发送：${it.name}" } ?: "本次连接尚未发送曲谱")
                    OutlinedButton(onClick = { vm.send("S", 8) }, enabled = enabled,
                        modifier = Modifier.fillMaxWidth()) { Text("播放下载曲") }
                    Text("使用琴上的单个下载槽；设备未就绪时会报告错误。",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    TextButton(onClick = goToScores) { Text("前往曲谱页 →") }
                }
                HorizontalDivider()
                ConsoleSection("快捷场景") {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { vm.scene(80, 0) }, enabled = enabled, modifier = Modifier.weight(1f)) { Text("清爽") }
                        OutlinedButton(onClick = { vm.scene(96, 2) }, enabled = enabled, modifier = Modifier.weight(1f)) { Text("空间") }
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
            SettingSwitch("测试模式", state.confirmed["M"], enabled) { vm.send("M", it) }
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

/** A visibly unavailable dial has no gesture handler and never invents a device reading. */
@Composable
private fun UnavailableDial(label: String, detail: String, modifier: Modifier) {
    val line = MaterialTheme.colorScheme.outline
    Column(modifier.padding(vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(label, style = MaterialTheme.typography.labelLarge)
        Box(Modifier.size(82.dp).semantics { contentDescription = "$label，手机调节尚未开放" },
            contentAlignment = Alignment.Center) {
            Canvas(Modifier.fillMaxSize()) {
                drawArc(line, 135f, 270f, false, topLeft = Offset(6.dp.toPx(), 6.dp.toPx()),
                    size = Size(size.width - 12.dp.toPx(), size.height - 12.dp.toPx()), style = Stroke(5.dp.toPx()))
            }
            Text("—", style = MaterialTheme.typography.titleLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
