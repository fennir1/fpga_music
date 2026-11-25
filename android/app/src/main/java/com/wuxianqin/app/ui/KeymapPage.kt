package com.wuxianqin.app.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.wuxianqin.app.*
import com.wuxianqin.app.keymap.*

private val DraftSaver = listSaver<KeymapDraft, String>(
    save = { it.fields + listOf(it.observed?.joinToString(",") ?: "", it.edited.toString()) },
    restore = { saved -> KeymapDraft(saved.take(12),
        saved[12].takeIf(String::isNotEmpty)?.split(",")?.map(String::toInt), saved[13].toBoolean()) }
)

@Composable
internal fun KeymapPage(state: AppState, vm: AppViewModel) {
    var draft by rememberSaveable(stateSaver = DraftSaver) { mutableStateOf(KeymapDraft()) }
    var advanced by rememberSaveable { mutableStateOf(false) }
    // Read once on entering this page/connection; never poll or retry endlessly after a failure.
    var readAttempted by remember { mutableStateOf(false) }
    val ready = state.link == Link.READY
    val editable = !state.busy && !state.recording
    val sendEnabled = ready && editable
    val snapshot = state.keys.takeIf { ready && KeyMapping.valid(it) }
    LaunchedEffect(snapshot, ready) { draft = draft.receive(snapshot) }
    LaunchedEffect(ready, editable) {
        if (!ready) readAttempted = false
        else if (editable && !readAttempted) {
            readAttempted = true
            vm.readKeys()
        }
    }
    val values = draft.pitches
    val scale = KeyMapping.identify(values)

    Panel("琴上键位 · 最后回读") {
        Text(snapshot?.let { describeMapping(it) } ?: "尚未读取设备键位",
            style = MaterialTheme.typography.titleLarge)
        if (snapshot != null) Text(pitchRange(snapshot), color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text("显示最近一次读取结果。琴上改过设置后，请重新读取。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        OutlinedButton(onClick = vm::readKeys, enabled = sendEnabled, modifier = Modifier.fillMaxWidth()) {
            Text(if (snapshot == null) "读取琴上键位" else "重新读取键位")
        }
    }

    Panel("编辑键位") {
        Surface(color = when (draft.status) {
            DraftStatus.INVALID -> MaterialTheme.colorScheme.errorContainer
            DraftStatus.MATCHED -> MaterialTheme.colorScheme.secondaryContainer
            else -> MaterialTheme.colorScheme.primaryContainer
        }, shape = MaterialTheme.shapes.small) {
            Text(when (draft.status) {
                DraftStatus.INVALID -> "请修正音高 · 每键需为 0–127 的整数"
                DraftStatus.UNVERIFIED -> "手机草稿 · 尚未与琴上键位核对"
                DraftStatus.MATCHED -> "与最后回读一致"
                DraftStatus.PENDING -> "有未应用的修改"
            }, Modifier.padding(horizontal = 12.dp, vertical = 8.dp), style = MaterialTheme.typography.labelLarge)
        }
        Text(values?.let(::describeMapping) ?: "自定义键位 · 输入未完成",
            style = MaterialTheme.typography.titleMedium)
        MusicLibrary.scales.entries.toList().chunked(2).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                row.forEach { (name, pitches) ->
                    FilterChip(selected = scale?.name == name, enabled = editable,
                        onClick = { draft = draft.use(pitches) }, label = { Text(name) }, modifier = Modifier.weight(1f))
                }
            }
        }
        Text("整体移调 · ${scale?.let { signed(it.semitones) + " 半音" } ?: "自定义音程"}",
            style = MaterialTheme.typography.labelLarge)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { KeyMapping.shift(values, -1)?.let { draft = draft.use(it) } },
                enabled = editable && KeyMapping.shift(values, -1) != null, modifier = Modifier.weight(1f)) { Text("−1 半音") }
            OutlinedButton(onClick = { scale?.let { draft = draft.use(MusicLibrary.scales.getValue(it.name)) } },
                enabled = editable && scale != null && scale.semitones != 0, modifier = Modifier.weight(1f)) { Text("归零") }
            OutlinedButton(onClick = { KeyMapping.shift(values, 1)?.let { draft = draft.use(it) } },
                enabled = editable && KeyMapping.shift(values, 1) != null, modifier = Modifier.weight(1f)) { Text("+1 半音") }
        }
        if (values != null) {
            Text("键位预览 · ${pitchRange(values)}", style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            values.chunked(6).forEachIndexed { row, pitches ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    pitches.forEachIndexed { column, pitch ->
                        Surface(modifier = Modifier.weight(1f), shape = MaterialTheme.shapes.small,
                            color = MaterialTheme.colorScheme.surfaceVariant) {
                            Column(Modifier.padding(horizontal = 3.dp, vertical = 8.dp)) {
                                Text("${row * 6 + column + 1}", style = MaterialTheme.typography.labelSmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                                Text(KeyMapping.note(pitch), style = MaterialTheme.typography.labelMedium)
                            }
                        }
                    }
                }
            }
        }
        TextButton(onClick = { advanced = !advanced }) { Text(if (advanced) "收起逐键编辑" else "逐键编辑 · MIDI 音高") }
        if (advanced) draft.fields.chunked(2).forEachIndexed { row, fields ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                fields.forEachIndexed { col, field ->
                    val index = row * 2 + col
                    val invalid = field.trim().toIntOrNull()?.let { it !in 0..127 } ?: true
                    OutlinedTextField(value = field, onValueChange = { draft = draft.edit(index, it) },
                        label = { Text("键 ${index + 1}") }, singleLine = true, enabled = editable,
                        isError = invalid, supportingText = { Text(if (invalid) "MIDI 0–127" else KeyMapping.note(field.trim().toInt())) },
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), modifier = Modifier.weight(1f))
                }
            }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TextButton(onClick = { draft = draft.use(KeyMapping.defaults) }, enabled = editable,
                modifier = Modifier.weight(1f)) { Text("默认半音草稿") }
            TextButton(onClick = { snapshot?.let { draft = draft.use(it) } },
                enabled = editable && snapshot != null && draft.status != DraftStatus.MATCHED,
                modifier = Modifier.weight(1f)) { Text("使用回读值") }
        }
        Text("选择音阶、移调和逐键编辑只改变手机草稿。应用前会关闭 LED 指引，避免灯位与自定义音高不一致。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Button(onClick = { values?.let(vm::applyKeys) }, enabled = sendEnabled && values != null,
            modifier = Modifier.fillMaxWidth()) { Text("应用到琴并核对") }
        if (!ready) Text("连接设备后可读取、应用；现在可以先编辑草稿。", style = MaterialTheme.typography.bodySmall)
        if (state.recording) Text("录音中暂不更改键位，请先停止并保存录音。", style = MaterialTheme.typography.bodySmall)
    }
    Panel("实体琴八度") {
        val octave = state.reading(2, "O", -2)
        Text(octave.value?.let { "${if (octave.fromDevice) "琴上最后回读" else "手机已确认"}：${signed(it)} 八度" } ?: "尚未读取八度",
            style = MaterialTheme.typography.bodyMedium)
        Text(octave.caption, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text("实体琴八度会另行叠加到键位表音高上；上方预览仅表示键位表。八度请在遥控页调整与刷新。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun signed(value: Int) = if (value > 0) "+$value" else "$value"
private fun describeMapping(values: List<Int>): String = KeyMapping.identify(values)?.let {
    "${it.name} · ${signed(it.semitones)} 半音"
} ?: "自定义键位"
private fun pitchRange(values: List<Int>): String =
    "${KeyMapping.note(values.min())}–${KeyMapping.note(values.max())} · MIDI ${values.min()}–${values.max()}"
