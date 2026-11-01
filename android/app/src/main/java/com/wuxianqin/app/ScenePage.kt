package com.wuxianqin.app

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier

@Composable
fun ScenePage(state: AppState, vm: AppViewModel) {
    var editing by rememberSaveable { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf("") }
    var timbre by rememberSaveable { mutableStateOf("0") }
    var volume by rememberSaveable { mutableStateOf("96") }
    var octave by rememberSaveable { mutableStateOf("0") }
    var effect by rememberSaveable { mutableStateOf("0") }
    var vibrato by rememberSaveable { mutableStateOf("0") }
    var keys by rememberSaveable { mutableStateOf((60..71).joinToString(",")) }
    var deleting by rememberSaveable { mutableStateOf<String?>(null) }
    fun fill(scene: SavedScene) {
        editing=scene.id;name=scene.name;timbre=scene.timbre.toString();volume=scene.volume.toString()
        octave=scene.octave.toString();effect=scene.effect.toString();vibrato=scene.vibrato.toString();keys=scene.keys.joinToString(",")
    }
    Panel("我的场景 · ${state.scenes.size}/${SceneArchive.MAX_SCENES}") {
        Text("保存音色、音量、八度、效果器、颤音和 12 键布局。应用时会停止播放、退出测试模式并关闭 LED 指引。")
        Text("当前设置来自本次连接的手机确认值；板上按钮的改动暂不会自动同步。")
        if(state.sceneStatus.isNotEmpty()) Text(state.sceneStatus)
        state.scenes.forEach { scene ->
            Text("${scene.name} · 音色 ${scene.timbre} · 音量 ${scene.volume} · 八度 ${scene.octave}")
            Row {
                TextButton(enabled=state.link==Link.READY && !state.busy && !state.recording,onClick={vm.applyScene(scene)}) { Text("应用") }
                TextButton(enabled=!state.busy,onClick={fill(scene)}) { Text("编辑") }
                TextButton(enabled=!state.busy,onClick={deleting=scene.id}) { Text("删除") }
            }
        }
        if(state.scenes.isEmpty()) Text("还没有自定义场景，可在下方新建。无需连接设备即可保存。")
    }
    Panel(if(editing.isEmpty()) "新建场景" else "编辑场景") {
        OutlinedButton(enabled=!state.busy,onClick={
            val c=state.confirmed
            val pitches=state.keys
            if(listOf("T","V","O","F","B").any { c[it]==null } || pitches==null) {
                vm.notice("请先设置音色、音量、八度、效果器和颤音，并在键位页读取键位；也可手动填写下方参数")
            } else {
                timbre=c.getValue("T").toString();volume=c.getValue("V").toString();octave=c.getValue("O").toString()
                effect=c.getValue("F").toString();vibrato=c.getValue("B").toString();keys=pitches.joinToString(",")
                vm.notice("已填入本次连接确认的设置，请命名并保存")
            }
        }) { Text("填入当前已确认设置") }
        OutlinedTextField(value=name,onValueChange={name=it},label={Text("场景名称（最多 40 字）")},modifier=Modifier.fillMaxWidth(),singleLine=true)
        OutlinedTextField(value=timbre,onValueChange={timbre=it},label={Text("音色编号：0–5；吉他为 7")},singleLine=true)
        OutlinedTextField(value=volume,onValueChange={volume=it},label={Text("音量：0–127")},singleLine=true)
        OutlinedTextField(value=octave,onValueChange={octave=it},label={Text("八度：-2 至 2")},singleLine=true)
        OutlinedTextField(value=effect,onValueChange={effect=it},label={Text("效果：0 干声 / 1 延迟 / 2 混响 / 3 合唱")},singleLine=true)
        OutlinedTextField(value=vibrato,onValueChange={vibrato=it},label={Text("颤音：0 关闭 / 1 开启")},singleLine=true)
        OutlinedTextField(value=keys,onValueChange={keys=it},label={Text("12 个键位音高，逗号分隔；每个 0–127")},modifier=Modifier.fillMaxWidth())
        Text("键位音高会再叠加八度偏移。保存仅写入手机，点击应用才发送给琴。")
        Button(enabled=!state.busy,onClick={
            runCatching {
                val scene=SavedScene(editing.ifEmpty { java.util.UUID.randomUUID().toString() },name,timbre.trim().toInt(),volume.trim().toInt(),
                    octave.trim().toInt(),effect.trim().toInt(),vibrato.trim().toInt(),keys.split(',','，').map { it.trim().toInt() })
                scene.validate();vm.saveScene(scene)
            }.onFailure { vm.notice(it.message ?: "请检查场景参数") }
        }) { Text(if(editing.isEmpty()) "另存为新场景" else "保存修改") }
        TextButton(enabled=!state.busy,onClick={editing="";name=""}) { Text("改为新建场景") }
    }
    deleting?.let { id ->
        AlertDialog(onDismissRequest={deleting=null},title={Text("删除场景？")},text={Text("删除手机保存的场景，不改变琴的当前设置。")},
            confirmButton={TextButton(onClick={vm.deleteScene(id);if(editing==id) { editing="";name="" };deleting=null}) { Text("删除") }},
            dismissButton={TextButton(onClick={deleting=null}) { Text("取消") }})
    }
}
