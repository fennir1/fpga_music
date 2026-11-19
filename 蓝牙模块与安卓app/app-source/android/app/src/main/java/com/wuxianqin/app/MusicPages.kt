package com.wuxianqin.app

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun TransferPanel(state: AppState) {
    val playing = state.board?.running == true && state.board?.song == 8
    val t = state.transfer
    Panel("下载与播放状态") {
        Text("手机已保存：草稿「${state.draft.name}」· 录音 ${state.takes.size} 份")
        Text(when {
            playing -> "正在琴上播放 · 下载槽 8 · tick ${state.board?.tick ?: 0}"
            t.phase == TransferPhase.SENDING -> "正在发送 ${t.sent}/${t.total}"
            t.phase == TransferPhase.RECEIVED -> "设备接收完成：${t.total} 个事件；尚未在琴上播放"
            t.phase == TransferPhase.FAILED -> "发送失败：${t.message}"
            state.downloadedSong != null -> "本次已下载：${state.downloadedSong?.name ?: ""}；尚未在琴上播放"
            else -> "尚未下载"
        })
        if (t.phase == TransferPhase.FAILED)
            Text("下一步：重新连接后整首重传；本地保存的曲谱/录音不会丢。",style=MaterialTheme.typography.bodySmall)
        Text("手机保存 ≠ 设备接收 ≠ 琴上播放，三者分开显示。",style=MaterialTheme.typography.bodySmall)
    }
}

@Composable
internal fun SongPage(state: AppState, vm: AppViewModel) {
    var index by rememberSaveable { mutableIntStateOf(0) }
    var bpm by rememberSaveable { mutableStateOf("100") }
    var shift by rememberSaveable { mutableIntStateOf(0) }
    val enabled=state.link==Link.READY && !state.busy && !state.recording
    PlaybackAssistPanel(state,vm)
    EditorPanel(state,vm)
    TransferPanel(state)
    Panel("曲谱库") {
        MusicLibrary.songs.forEachIndexed { i,song ->
            FilterChip(selected=index==i,onClick={index=i},label={Text(song.name)})
        }
        NumberField("速度 BPM（30–240）",bpm) { bpm=it }
        Text("半音移调：${if(shift>0) "+" else ""}$shift")
        Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick={shift--},enabled=shift> -24) { Text("−1") }
            OutlinedButton(onClick={shift=0}) { Text("还原") }
            OutlinedButton(onClick={shift++},enabled=shift<24) { Text("+1") }
        }
        Text("${MusicLibrary.songs[index].events.size} 个事件 · 留一拍前奏 · 只发送音符")
        Text("下载会替换板上旧下载曲谱，并先停止播放；失败后需整首重传。",style=MaterialTheme.typography.bodySmall)
        Button(enabled=enabled,onClick={
            runCatching { MusicLibrary.songs[index].copy(bpm=bpm.toIntOrNull() ?: 0).transpose(shift) }
                .onSuccess(vm::download).onFailure { vm.notice(it.message ?: "参数无效") }
        }) { Text("下载到琴") }
        if(state.total>0) Text("已发送 ${state.progress}/${state.total}；以下载完成提示为准")
        Button(enabled=enabled,onClick={vm.send("S",8)}) { Text("播放下载槽") }
        OutlinedButton(enabled=enabled,onClick={vm.send("X")}) { Text("停止播放") }
    }
}

@Composable
internal fun KeyPage(state: AppState, vm: AppViewModel) {
    var fields by remember(state.keys) { mutableStateOf((state.keys ?: (60..71).toList()).map(Int::toString)) }
    val enabled=state.link==Link.READY && !state.busy && !state.recording
    Panel("12 键自定义") {
        Text(if(state.keys==null) "尚未读取设备键位；下方为编辑草稿" else "已从设备读取，可编辑后整组应用")
        OutlinedButton(enabled=enabled,onClick=vm::readKeys) { Text("读取当前键位") }
        MusicLibrary.scales.forEach { (name,values) ->
            FilterChip(selected=false,onClick={fields=values.map(Int::toString)},label={Text(name)})
        }
        Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            listOf(-1,1).forEach { delta ->
                OutlinedButton(onClick={
                    val values=fields.map { it.toIntOrNull()?.plus(delta) }
                    if(values.all { it!=null && it in 0..127 }) fields=values.map { it.toString() }
                    else vm.notice("移调后有音高越界，请检查 0–127 范围")
                }) { Text(if(delta>0) "整体 +1 半音" else "整体 −1 半音") }
            }
        }
        fields.chunked(2).forEachIndexed { row,values ->
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                values.forEachIndexed { col,value ->
                    val idx=row*2+col
                    OutlinedTextField(value=value,onValueChange={v->fields=fields.toMutableList().also { it[idx]=v }},
                        label={Text("键 ${idx+1} · MIDI")},singleLine=true,modifier=Modifier.weight(1f),
                        keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number))
                }
            }
        }
        Text("应用前会关闭 LED 指引：当前固件的自定义键位与灯位可能不一致。八度偏移还会叠加到键位音高上。",style=MaterialTheme.typography.bodySmall)
        Button(enabled=enabled,onClick={
            val values=fields.map { it.toIntOrNull() }
            if(values.any { it==null || it !in 0..127 }) vm.notice("请填写 12 个 0–127 的整数")
            else vm.applyKeys(values.filterNotNull())
        }) { Text("应用全部键位并回读") }
    }
}

@Composable
internal fun RecordingPage(state: AppState, vm: AppViewModel) {
    var bpm by rememberSaveable { mutableStateOf("100") }
    var exportText by rememberSaveable { mutableStateOf("") }
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    val export=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        if(uri!=null) scope.launch {
            runCatching { withContext(Dispatchers.IO) {
                val stream=context.contentResolver.openOutputStream(uri) ?: error("无法打开目标文件")
                stream.bufferedWriter(Charsets.US_ASCII).use { it.write(exportText) }
            } }.onSuccess { vm.notice("曲谱文本已导出") }.onFailure { vm.notice("导出失败：${it.message}") }
        }
    }
    val ready=state.link==Link.READY && !state.busy
    PlaybackAssistPanel(state,vm)
    TakeLibraryPanel(state,vm)
    TransferPanel(state)
    Panel("演奏录音 · 音符记录") {
        Text(if(state.recording) "正在录制 · ${state.recordCount} 个音符" else "已保存 ${state.recorded.size} 个音符")
        Text(state.recordLabel)
        Text("不记录声音。自动播放与手弹可能混合；STATE 只能提供来源提示。停止后会另存为一份录音（最多 50 份）。",style=MaterialTheme.typography.bodySmall)
        if(state.recording) Button(onClick=vm::stopRecording) { Text("停止并保存") }
        else Button(enabled=ready,onClick=vm::startRecording) { Text("开始新录制") }
        if(state.demo) {
            Text("模拟按键（无声音；请逐个点击）")
            Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                listOf(60,62,64).forEach { pitch -> OutlinedButton(enabled=state.recording && state.board?.running!=true,
                    onClick={vm.demoTap(pitch)}) { Text("$pitch") } }
            }
        }
        NumberField("回传／导出速度 BPM（30–240）",bpm) { bpm=it }
        Text("时间按所选 BPM 换算为 tick；长音会拆分并重新起音。缺少释音时在停止点估算收音，超过 255 事件或键槽冲突会提示。",style=MaterialTheme.typography.bodySmall)
        Button(enabled=!state.recording && state.recorded.isNotEmpty(),onClick={
            runCatching { vm.recordedSong(bpm.toIntOrNull() ?: 0).text() }.onSuccess {
                exportText=it; export.launch("wuxianqin-take.txt")
            }.onFailure { vm.notice(it.message ?: "无法导出") }
        }) { Text("导出曲谱文本") }
        OutlinedButton(enabled=ready && !state.recording && state.recorded.isNotEmpty(),onClick={
            runCatching { vm.recordedSong(bpm.toIntOrNull() ?: 0) }.onSuccess(vm::download)
                .onFailure { vm.notice(it.message ?: "无法回传") }
        }) { Text("将录音下载回琴") }
        OutlinedButton(enabled=ready && !state.recording,onClick={vm.send("S",8)}) { Text("播放下载槽") }
        state.recorded.takeLast(8).forEach { Text("音高 ${it.pitch} · 力度 ${it.velocity} · ${it.startMs}ms 起 · ${it.durationMs}ms 长",style=MaterialTheme.typography.bodySmall) }
    }
}

@Composable
private fun NumberField(label:String,value:String,change:(String)->Unit) {
    OutlinedTextField(value=value,onValueChange=change,label={Text(label)},singleLine=true,
        keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number),modifier=Modifier.fillMaxWidth())
}

@Composable
internal fun PlaybackAssistPanel(state: AppState, vm: AppViewModel) {
    val next=PlaybackAssist.next(state.downloadedSong,state.board,state.clock-state.stateAt)
    val ready=state.link==Link.READY && !state.busy && !state.recording
    Panel("下载曲谱 · 播放辅助") {
        Text("本次下载：${state.downloadedSong?.name ?: "未知，请先下载"}")
        Text(if(next==null) "暂无下一音提示（需播放本次下载曲谱且收到新鲜状态）"
            else "下一音 MIDI ${next.pitch} · 约 ${next.seconds} 秒后")
        Text("根据手机保存的谱和 STATE 估算，不是板子预取数据；内置曲目不提供此提示。",style=MaterialTheme.typography.bodySmall)
        if(state.repeating) Button(onClick={vm.stopRepeat();vm.send("X")},enabled=!state.busy) { Text("停止重复播放") }
        else OutlinedButton(onClick=vm::startRepeat,enabled=ready && state.downloadedSong!=null) { Text("重复播放下载槽") }
        Text("手机收到曲终状态后重新播放，会有间隔；不支持无缝循环或叠录。请保持 App 前台。",style=MaterialTheme.typography.bodySmall)
    }
}

@Composable
internal fun TakeLibraryPanel(state:AppState,vm:AppViewModel) {
    val selected=state.takes.find { it.id==state.selectedTake }
    var name by remember(selected) { mutableStateOf(selected?.name ?: "") }
    var deleting by remember { mutableStateOf<String?>(null) }
    deleting?.let { id ->
        AlertDialog(onDismissRequest={deleting=null},title={Text("删除这份录音？")},
            text={Text("删除后无法撤销。需要保留时请先选中并导出。")},
            confirmButton={TextButton(onClick={vm.deleteTake(id);deleting=null}) { Text("删除") }},
            dismissButton={TextButton(onClick={deleting=null}) { Text("取消") }})
    }
    Panel("我的录音 · ${state.takes.size}/50") {
        Text("停止录制后自动另存；选中后使用下方导出、回传按钮。卸载应用会清空录音库。",style=MaterialTheme.typography.bodySmall)
        if(state.takes.isEmpty()) Text("还没有保存的录音")
        state.takes.forEach { take ->
            OutlinedButton(enabled=!state.recording,onClick={vm.selectTake(take.id)},modifier=Modifier.fillMaxWidth()) {
                Column { Text("${if(take.id==state.selectedTake) "● " else ""}${take.name} · ${take.notes.size} 音符");Text(take.label,style=MaterialTheme.typography.bodySmall) }
            }
        }
        if(selected!=null) {
            OutlinedTextField(value=name,onValueChange={name=it},label={Text("选中录音名称")},singleLine=true,modifier=Modifier.fillMaxWidth())
            Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                Button(enabled=!state.recording,onClick={vm.renameTake(selected.id,name)}) { Text("重命名") }
                TextButton(enabled=!state.recording,onClick={deleting=selected.id}) { Text("删除所选") }
            }
        }
    }
}
