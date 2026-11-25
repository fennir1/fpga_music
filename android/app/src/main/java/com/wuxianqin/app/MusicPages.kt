package com.wuxianqin.app

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.wuxianqin.app.ui.MusicWorkflow
import com.wuxianqin.app.ui.SlotPhase
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun TransferPanel(state: AppState) {
    val status = MusicWorkflow.slot(state.transfer, state.link == Link.READY, state.board,
        state.clock - state.stateAt, state.downloadedSong?.name, state.busy)
    Panel("琴上下载槽 · 1 首") {
        Text(status.title, style = MaterialTheme.typography.titleLarge,
            color = if (status.phase == SlotPhase.FAILED) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)
        val name = state.downloadedSong?.name ?: state.transfer.songName.takeIf(String::isNotBlank)
        if (name != null) Text("本次传输：$name")
        Text(status.detail, style = MaterialTheme.typography.bodyMedium)
        status.progress?.let { LinearProgressIndicator(progress = { it }, modifier = Modifier.fillMaxWidth()) }
        if (status.phase == SlotPhase.FAILED)
            Text("手机上的曲谱和录音仍保留。请按上方原因检查曲谱或连接，修正后整首重传。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text("新下载会覆盖旧曲。设备接收完成后，需另行点击播放。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
internal fun SongPage(state: AppState, vm: AppViewModel) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val tabs = rememberSaveableStateHolder()
    var pending by remember { mutableStateOf<Song?>(null) }
    DownloadConfirmation(pending, state, dismiss = { pending = null }) { song ->
        pending = null
        vm.download(song)
        tab = 2
    }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Text("选曲或导入 → 下载到琴 → 点击播放", style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        MusicTabs(listOf("示例曲谱", "我的曲谱", "琴上播放"), tab) { tab = it }
        tabs.SaveableStateProvider("score-$tab") {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                when (tab) {
                    0 -> ExampleSongPanel(state) { pending = it }
                    1 -> EditorPanel(state, vm, onDownload = { pending = it })
                    2 -> {
                        TransferPanel(state)
                        DownloadPlaybackPanel(state, vm)
                        var assist by rememberSaveable { mutableStateOf(false) }
                        TextButton(onClick = { assist = !assist }) { Text(if (assist) "收起播放辅助" else "播放辅助 · 重复播放与下一音") }
                        if (assist) PlaybackAssistPanel(state, vm)
                    }
                }
            }
        }
    }
}

@Composable
private fun ExampleSongPanel(state: AppState, download: (Song) -> Unit) {
    var index by rememberSaveable { mutableIntStateOf(0) }
    var bpm by rememberSaveable { mutableStateOf("100") }
    var shift by rememberSaveable { mutableIntStateOf(0) }
    val candidate = remember(index, bpm, shift) {
        runCatching { MusicLibrary.songs[index].copy(bpm = bpm.toIntOrNull() ?: 0).transpose(shift) }
    }
    Panel("选择一首试弹曲谱") {
        Text("这些是手机上的示例曲谱。琴上自带的六首自动播放曲目请到遥控页选择。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        MusicLibrary.songs.forEachIndexed { i, song ->
            FilterChip(selected = index == i, onClick = { index = i }, label = { Text(song.name) }, modifier = Modifier.fillMaxWidth())
        }
        NumberField("播放速度 BPM · 30–240", bpm) { bpm = it }
        Text("整体移调：${if (shift > 0) "+" else ""}$shift 半音")
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { shift-- }, enabled = shift > -24, modifier = Modifier.weight(1f)) { Text("−1") }
            OutlinedButton(onClick = { shift = 0 }, modifier = Modifier.weight(1f)) { Text("归零") }
            OutlinedButton(onClick = { shift++ }, enabled = shift < 24, modifier = Modifier.weight(1f)) { Text("+1") }
        }
        candidate.getOrNull()?.let { SongSummary(it) }
        candidate.exceptionOrNull()?.let { Text(it.message ?: "请检查速度和移调", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
        Button(enabled = state.canTransfer() && candidate.isSuccess,
            onClick = { candidate.getOrNull()?.let(download) }, modifier = Modifier.fillMaxWidth()) { Text("下载这首到琴") }
        TransferAvailability(state)
    }
}

@Composable
internal fun DownloadConfirmation(song: Song?, state: AppState, dismiss: () -> Unit, confirm: (Song) -> Unit) {
    song?.let { candidate ->
        AlertDialog(onDismissRequest = dismiss, title = { Text("下载到琴？") },
            text = { Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(candidate.name)
                SongSummary(candidate)
                Text("会先停止播放，并替换琴上唯一的下载曲。手机保存的内容不受影响。下载完成后，仍需点击播放。")
            } },
            confirmButton = { TextButton(enabled = state.canTransfer(), onClick = { confirm(candidate) }) { Text("开始下载") } },
            dismissButton = { TextButton(onClick = dismiss) { Text("取消") } })
    }
}

@Composable
internal fun DownloadPlaybackPanel(state: AppState, vm: AppViewModel) {
    Panel("播放与停止") {
        Button(enabled = state.canTransfer(), onClick = { vm.send("S", 8) }, modifier = Modifier.fillMaxWidth()) { Text("播放琴上下载曲") }
        OutlinedButton(enabled = state.link == Link.READY && !state.busy,
            onClick = { vm.stopRepeat(); vm.send("X") }, modifier = Modifier.fillMaxWidth()) { Text("停止播放") }
        if (state.downloadedSong == null) Text("本次连接尚未确认下载内容。可尝试播放琴上已有曲目，空槽时设备会提示错误。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        TransferAvailability(state)
        Text("下载曲在 HDMI 上使用普通演奏画面。该行为需要烧录支持下载槽的新固件。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
internal fun RecordingPage(state: AppState, vm: AppViewModel) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val tabs = rememberSaveableStateHolder()
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        MusicTabs(listOf("录制", "录音库"), tab) { tab = it }
        if (state.recording && tab == 1) {
            Panel("正在录制 · ${state.recordCount} 个音符") {
                Button(onClick = { vm.stopRecording() }, modifier = Modifier.fillMaxWidth()) { Text("停止并保存") }
            }
        }
        tabs.SaveableStateProvider("recording-$tab") {
            Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                if (tab == 0) RecordingCapturePanel(state, vm) { tab = 1 }
                else {
                    TakeLibraryPanel(state, vm)
                    RecordedTakeActions(state, vm)
                    TransferPanel(state)
                    DownloadPlaybackPanel(state, vm)
                }
            }
        }
    }
}

@Composable
private fun RecordingCapturePanel(state: AppState, vm: AppViewModel, library: () -> Unit) {
    val full = state.takes.size >= TakeArchive.MAX_TAKES
    Panel("记录一次演奏") {
        Text(if (state.recording) "录制中 · ${state.recordCount} 个音符" else "准备录制", style = MaterialTheme.typography.headlineSmall)
        Text("记录弹奏的音高和时值，保存后可下载回琴播放。", color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text("这是音符记录，不是麦克风音频录音。", style = MaterialTheme.typography.bodySmall)
        if (state.recording) {
            Text(state.recordLabel, style = MaterialTheme.typography.bodySmall)
            Button(onClick = { vm.stopRecording(); library() }, modifier = Modifier.fillMaxWidth()) { Text("停止并保存到录音库") }
        } else Button(enabled = state.link == Link.READY && !state.busy && !full,
            onClick = vm::startRecording, modifier = Modifier.fillMaxWidth()) { Text("开始新录制") }
        if (full) Text("录音库已满，请先导出或删除旧录音。", color = MaterialTheme.colorScheme.error)
        if (state.link != Link.READY) Text("连接设备后即可开始；已有录音仍可在录音库查看与导出。", style = MaterialTheme.typography.bodySmall)
        if (state.demo) {
            Text("模拟按键 · 无声音", style = MaterialTheme.typography.labelLarge)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(60, 62, 64).forEach { pitch ->
                    OutlinedButton(enabled = state.recording && state.board?.running != true,
                        onClick = { vm.demoTap(pitch) }, modifier = Modifier.weight(1f)) { Text("$pitch") }
                }
            }
        }
        Text("自动播放中的音符可能与手弹混合。想单独记录手弹时，请先停止自动播放。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        OutlinedButton(onClick = library, modifier = Modifier.fillMaxWidth()) { Text("查看录音库 · ${state.takes.size} 份") }
    }
}

@Composable
private fun RecordedTakeActions(state: AppState, vm: AppViewModel) {
    var bpm by rememberSaveable { mutableStateOf("100") }
    var exportText by rememberSaveable { mutableStateOf("") }
    var pending by remember { mutableStateOf<Song?>(null) }
    var details by rememberSaveable { mutableStateOf(false) }
    val selected = state.takes.find { it.id == state.selectedTake }
    val title = selected?.name ?: "当前录音"
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        if (uri != null) scope.launch {
            runCatching { withContext(Dispatchers.IO) {
                val stream = context.contentResolver.openOutputStream(uri) ?: error("无法打开目标文件")
                stream.bufferedWriter(Charsets.US_ASCII).use { it.write(exportText) }
            } }.onSuccess { vm.notice("录音曲谱已导出") }.onFailure { vm.notice("导出失败：${it.message}") }
        }
    }
    val candidate = remember(state.recorded, bpm, title) {
        runCatching { NoteRecorder.toSong(state.recorded, bpm.toIntOrNull() ?: 0).copy(name = title) }
    }
    DownloadConfirmation(pending, state, dismiss = { pending = null }) { song -> pending = null; vm.download(song) }
    if (state.recorded.isEmpty() || state.recording) return
    Panel("选中录音 · $title") {
        Text("${state.recorded.size} 个音符 · ${MusicWorkflow.durationLabel(state.recorded.maxOf { it.startMs + it.durationMs })}")
        Text(state.recordLabel, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        NumberField("回传 / 导出速度 BPM · 30–240", bpm) { bpm = it }
        candidate.getOrNull()?.let { Text("转换后 ${it.events.size} 个事件 · 可下载", color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.bodySmall) }
        candidate.exceptionOrNull()?.let { Text("暂不能回传：${it.message ?: "请检查速度或录音内容"}", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
        Button(enabled = state.canTransfer() && candidate.isSuccess,
            onClick = { candidate.getOrNull()?.let { pending = it } }, modifier = Modifier.fillMaxWidth()) { Text("将这份录音下载到琴") }
        OutlinedButton(enabled = candidate.isSuccess, onClick = {
            candidate.getOrNull()?.let { exportText = it.text(); export.launch("wuxianqin-take.txt") }
        }, modifier = Modifier.fillMaxWidth()) { Text("导出音符曲谱文本") }
        Text("回传会覆盖琴上旧下载曲，完成后在下方点击播放。长音可能拆成多个事件，缺失释音会按停止点估算。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        TextButton(onClick = { details = !details }) { Text(if (details) "收起音符明细" else "查看最近 8 个音符") }
        if (details) state.recorded.takeLast(8).forEach {
            Text("MIDI ${it.pitch} · ${it.startMs} ms 起 · ${it.durationMs} ms 长", style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun NumberField(label: String, value: String, change: (String) -> Unit) {
    OutlinedTextField(value = value, onValueChange = change, label = { Text(label) }, singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), modifier = Modifier.fillMaxWidth())
}

@Composable
internal fun PlaybackAssistPanel(state: AppState, vm: AppViewModel) {
    val next = PlaybackAssist.next(state.downloadedSong, state.board, state.clock - state.stateAt)
    Panel("播放辅助") {
        Text(if (next == null) "暂无下一音提示" else "下一音 MIDI ${next.pitch} · 约 ${next.seconds} 秒后")
        Text("根据本次下载曲谱和设备播放状态估算；内置曲不提供此提示。", style = MaterialTheme.typography.bodySmall)
        if (state.repeating) Button(onClick = { vm.stopRepeat(); vm.send("X") }, enabled = state.link == Link.READY && !state.busy,
            modifier = Modifier.fillMaxWidth()) { Text("停止重复播放") }
        else OutlinedButton(onClick = vm::startRepeat, enabled = state.canTransfer() && state.downloadedSong != null,
            modifier = Modifier.fillMaxWidth()) { Text("重复播放下载曲") }
        Text("由手机在曲终后重新播放，曲间有间隔。请保持 App 前台；不支持无缝循环或叠录。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
internal fun TakeLibraryPanel(state: AppState, vm: AppViewModel) {
    val selected = state.takes.find { it.id == state.selectedTake }
    var name by rememberSaveable(selected?.id, selected?.name) { mutableStateOf(selected?.name ?: "") }
    var deleting by remember { mutableStateOf<String?>(null) }
    var page by rememberSaveable { mutableIntStateOf(0) }
    val lastPage = ((state.takes.size - 1) / 6).coerceAtLeast(0)
    val displayPage = page.coerceIn(0, lastPage)
    deleting?.let { id ->
        val takeName = state.takes.find { it.id == id }?.name ?: "这份录音"
        AlertDialog(onDismissRequest = { deleting = null }, title = { Text("删除「$takeName」？") },
            text = { Text("删除后无法撤销。需要保留时，请先选中并导出。") },
            confirmButton = { TextButton(enabled = !state.recording, onClick = { vm.deleteTake(id); deleting = null }) { Text("删除") } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text("取消") } })
    }
    Panel("手机录音库 · ${state.takes.size}/${TakeArchive.MAX_TAKES}") {
        if (state.takes.isEmpty()) Text("还没有录音。到「录制」页记录一小段演奏，停止后会自动保存。")
        state.takes.drop(displayPage * 6).take(6).forEach { take ->
            FilterChip(selected = take.id == state.selectedTake, enabled = !state.recording,
                onClick = { vm.selectTake(take.id) }, modifier = Modifier.fillMaxWidth(), label = {
                    Column(Modifier.padding(vertical = 6.dp)) {
                        Text(take.name)
                        Text("${take.notes.size} 个音符 · ${MusicWorkflow.durationLabel(take.notes.maxOfOrNull { it.startMs + it.durationMs } ?: 0)}",
                            style = MaterialTheme.typography.bodySmall)
                    }
                })
        }
        if (lastPage > 0) Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(enabled = displayPage > 0, onClick = { page = displayPage - 1 }) { Text("上一页") }
            Text("${displayPage + 1} / ${lastPage + 1}", Modifier.padding(top = 12.dp))
            TextButton(enabled = displayPage < lastPage, onClick = { page = displayPage + 1 }) { Text("下一页") }
        }
        if (selected != null) {
            OutlinedTextField(value = name, onValueChange = { name = it }, label = { Text("选中录音名称") },
                singleLine = true, enabled = !state.recording, modifier = Modifier.fillMaxWidth())
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(enabled = !state.recording && name.trim().length in 1..60,
                    onClick = { vm.renameTake(selected.id, name) }, modifier = Modifier.weight(1f)) { Text("保存名称") }
                TextButton(enabled = !state.recording, onClick = { deleting = selected.id }, modifier = Modifier.weight(1f)) { Text("删除所选") }
            }
        }
        Text("录音保存在这台手机。卸载应用会清空录音库，需要保留时请导出。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
internal fun SongSummary(song: Song) {
    Text("${song.events.size} 个事件 · ${song.bpm} BPM · ${MusicWorkflow.durationLabel(MusicWorkflow.durationMs(song))}",
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
internal fun TransferAvailability(state: AppState) {
    val text = when {
        state.link != Link.READY -> "连接设备后可下载和播放；现在可以先准备内容。"
        state.recording -> "请先停止并保存录音，再下载或切换播放。"
        state.busy -> "正在与设备通信，请稍候。"
        else -> null
    }
    text?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
}

private fun AppState.canTransfer() = link == Link.READY && !busy && !recording

@Composable
private fun MusicTabs(labels: List<String>, selected: Int, choose: (Int) -> Unit) {
    TabRow(selectedTabIndex = selected, containerColor = MaterialTheme.colorScheme.background) {
        labels.forEachIndexed { index, label -> Tab(selected = selected == index, onClick = { choose(index) }, text = { Text(label) }) }
    }
}
