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
internal fun EditorPanel(state:AppState,vm:AppViewModel,onDownload:(Song)->Unit) {
    val draft=state.draft
    var name by rememberSaveable(draft.name) { mutableStateOf(draft.name) }
    var bpm by rememberSaveable(draft.bpm,draft.fptOverride) { mutableStateOf(draft.bpm.toString()) }
    var editing by rememberSaveable { mutableStateOf(false) }
    var formatHelp by rememberSaveable { mutableStateOf(false) }
    var selected by rememberSaveable { mutableIntStateOf(-1) }
    var page by rememberSaveable { mutableIntStateOf(0) }
    var start by rememberSaveable { mutableStateOf("48") }
    var duration by rememberSaveable { mutableStateOf("48") }
    var pitch by rememberSaveable { mutableStateOf("60") }
    var velocity by rememberSaveable { mutableStateOf("20") }
    var output by rememberSaveable { mutableStateOf("") }
    var replace by remember { mutableStateOf<Song?>(null) }
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    val importLauncher=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if(uri!=null) scope.launch {
            runCatching { withContext(Dispatchers.IO) {
                val stream=context.contentResolver.openInputStream(uri) ?: error("无法打开文件")
                stream.use { SongTextCodec.read(it) }
            } }.onSuccess { replace=it }.onFailure { vm.notice("导入失败：${it.message}") }
        }
    }
    val export=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        if(uri!=null) scope.launch {
            runCatching { withContext(Dispatchers.IO) {
                val stream=context.contentResolver.openOutputStream(uri) ?: error("无法打开目标文件")
                stream.bufferedWriter(Charsets.US_ASCII).use { it.write(output) }
            } }.onSuccess { vm.notice("草稿已导出") }.onFailure { vm.notice("导出失败：${it.message}") }
        }
    }
    replace?.let { candidate ->
        AlertDialog(onDismissRequest={replace=null},title={Text("替换手机曲谱草稿？")},
            text={Text("将载入 ${candidate.name}，共 ${candidate.events.size} 个事件。当前草稿会被替换，不会下载到琴。")},
            confirmButton={TextButton(onClick={vm.setDraft(candidate);selected=-1;page=0;replace=null}) { Text("替换草稿") }},
            dismissButton={TextButton(onClick={replace=null}) { Text("取消") }})
    }
    Panel("手机曲谱草稿") {
        Text(draft.name,style=MaterialTheme.typography.titleLarge)
        SongSummary(draft)
        Text("保存在这台手机；导入和编辑后，需另行下载到琴。",style=MaterialTheme.typography.bodySmall,
            color=MaterialTheme.colorScheme.onSurfaceVariant)
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick={importLauncher.launch(arrayOf("text/*","application/octet-stream"))},modifier=Modifier.weight(1f)) { Text("导入曲谱文本") }
            OutlinedButton(onClick={output=draft.text();export.launch("wuxianqin-score.txt")},modifier=Modifier.weight(1f)) { Text("导出草稿") }
        }
        Button(enabled=state.link==Link.READY && !state.busy && !state.recording,
            onClick={onDownload(draft)},modifier=Modifier.fillMaxWidth()) { Text("下载已保存草稿到琴") }
        TransferAvailability(state)
        TextButton(onClick={formatHelp=!formatHelp}) { Text(if(formatHelp) "收起导入说明" else "支持什么格式？") }
        if(formatHelp) {
            Text("支持本 App 导出的音符曲谱文本：一行 SB、若干行 E、最后一行 SE。暂不支持 MIDI 文件、音频、PDF 或谱面图片。",style=MaterialTheme.typography.bodySmall)
            Text("可先导出示例草稿查看格式，再修改或重新导入。导入只替换手机草稿，不会自动发送。",style=MaterialTheme.typography.bodySmall)
        }
        OutlinedButton(onClick={editing=!editing},modifier=Modifier.fillMaxWidth()) { Text(if(editing) "收起曲谱编辑器" else "编辑名称、速度与音符") }
        if(!editing) return@Panel
        HorizontalDivider()
        Text("音符事件编辑器",style=MaterialTheme.typography.titleMedium)
        Text("1 tick = 1/48 拍。编辑音符会保存有效草稿；名称与速度需点击保存。",style=MaterialTheme.typography.bodySmall)
        Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick={replace=Song("空白起步",100,listOf(NoteEvent(48,48,60)))}) { Text("新建旋律") }
            OutlinedButton(onClick={replace=MusicLibrary.songs[0]}) { Text("载入小星星") }
        }
        OutlinedTextField(value=name,onValueChange={name=it},label={Text("名称（1–60 字符）")},singleLine=true,modifier=Modifier.fillMaxWidth())
        OutlinedTextField(value=bpm,onValueChange={bpm=it},label={Text("速度 BPM（30–240）")},singleLine=true,
            keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number),modifier=Modifier.fillMaxWidth())
        Text("实际 fpt=${draft.fpt}" + if(draft.fptOverride!=null) "（保留导入值；应用速度后重新计算）" else "")
        Button(onClick={
            val speed=bpm.toIntOrNull()
            if(speed==null || speed !in 30..240) vm.notice("请输入 30–240 BPM")
            else vm.setDraft(draft.copy(name=name,bpm=speed,fptOverride=if(speed==draft.bpm) draft.fptOverride else null))
        }) { Text("保存名称／速度") }
        OutlinedButton(onClick={
            val speed=bpm.toIntOrNull()
            if(speed==null || speed !in 30..240) vm.notice("请输入 30–240 BPM")
            else vm.setDraft(draft.copy(name=name,bpm=speed,fptOverride=null))
        }) { Text("按输入 BPM 重算速度") }
        Text("${draft.events.size} 个音符 · 选择一条后修改，或添加音符；不支持音频或谱面图片导入。")
        val maxPage=(draft.events.size-1)/12
        val displayPage=page.coerceIn(0,maxPage)
        draft.events.drop(displayPage*12).take(12).forEachIndexed { offset,event ->
            val i=displayPage*12+offset
            OutlinedButton(onClick={selected=i;start=event.start.toString();duration=event.duration.toString();pitch=event.pitch.toString();velocity=event.velocity.toString()},modifier=Modifier.fillMaxWidth()) {
                Text("${if(selected==i) "● " else ""}${i+1}：起点 ${event.start} · 时长 ${event.duration} · MIDI ${event.pitch} · 力度 ${event.velocity}")
            }
        }
        Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            TextButton(enabled=displayPage>0,onClick={page=displayPage-1}) { Text("上一页") }
            Text("${displayPage+1}/${maxPage+1}")
            TextButton(enabled=displayPage<maxPage,onClick={page=displayPage+1}) { Text("下一页") }
        }
        listOf("起始 tick ≥1" to start,"时长 tick 1–255" to duration,"MIDI 音高 0–127" to pitch,"力度 1–31" to velocity).forEachIndexed { i,(label,value) ->
            OutlinedTextField(value=value,onValueChange={when(i){0->start=it;1->duration=it;2->pitch=it;else->velocity=it}},label={Text(label)},singleLine=true,
                keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number),modifier=Modifier.fillMaxWidth())
        }
        fun commit(edit:Boolean) {
            runCatching {
                val event=NoteEvent(start.toInt(),duration.toInt(),pitch.toInt(),velocity.toInt())
                val events=draft.events.toMutableList()
                if(edit) { require(selected in events.indices) { "请先选择一条音符" };events[selected]=event } else events+=event
                draft.copy(events=events.sortedBy { it.start }).validate()
            }.onSuccess { vm.setDraft(it);selected=-1 }.onFailure { vm.notice("编辑失败：${it.message}") }
        }
        Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
            Button(onClick={commit(false)},enabled=draft.events.size<255) { Text("添加音符") }
            OutlinedButton(onClick={commit(true)},enabled=selected in draft.events.indices) { Text("修改所选") }
        }
        TextButton(enabled=selected in draft.events.indices && draft.events.size>1,onClick={
            vm.setDraft(draft.copy(events=draft.events.filterIndexed { i,_->i!=selected }));selected=-1
        }) { Text("删除所选音符") }
        Text("休止通过起始 tick 留空表示；最多 255 事件、四复音，同音名重叠会拒绝。最后一条保留，可修改或新建。",style=MaterialTheme.typography.bodySmall)
        Text("下载与导出始终使用上方显示的已保存草稿。",style=MaterialTheme.typography.bodySmall)
    }
}
