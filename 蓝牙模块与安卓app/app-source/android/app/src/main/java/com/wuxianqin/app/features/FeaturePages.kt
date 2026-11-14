package com.wuxianqin.app.features

import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp

/** Standalone Compose panel, call FeaturePages(controller) from an existing page.
 * Eight separate key targets allow concurrent fingers; each owns one remote slot.
 * Navigation/onStop must ALSO call leavePerformance (see update note).
 */
@Composable
fun FeaturePages(controller: FeatureController) {
    val state by controller.state.collectAsState()
    var page by remember { mutableStateOf(0) }
    var song by remember { mutableStateOf(0) }
    var rhythm by remember { mutableStateOf(false) }
    var base by remember { mutableStateOf(60) }
    DisposableEffect(controller) { onDispose { controller.leavePerformance() } }
    Column(Modifier.fillMaxWidth().padding(4.dp), verticalArrangement=Arrangement.spacedBy(10.dp)) {
        Text("扩展演奏", style=MaterialTheme.typography.titleLarge)
        Text(state.notice)
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(4.dp)) {
            listOf("跟弹游戏","手机琴键","鼓垫").forEachIndexed { i,name ->
                OutlinedButton(modifier=Modifier.weight(1f),contentPadding=PaddingValues(horizontal=4.dp,vertical=8.dp),onClick={controller.leavePerformance();page=i},enabled=state.connected && !state.busy) { Text(name) }
            }
        }
        when(page) {
            0 -> {
                listOf("Do-Re-Mi认键","小星星节选","节奏练习","已下载游戏曲谱").forEachIndexed { i,name ->
                    Row { RadioButton(selected=song==i,onClick={song=i},enabled=!state.busy);Text(name,Modifier.padding(top=12.dp)) }
                }
                Row { Switch(checked=rhythm,onCheckedChange={rhythm=it});Text(if(rhythm) "节奏挑战（判起音）" else "弹对推进",Modifier.padding(12.dp)) }
                Text("请用实体琴键作答。当前版本不考核长按时值。")
                Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                    Button(onClick={controller.startGame(song,rhythm)},enabled=state.connected && !state.busy) {Text("开始")}
                    OutlinedButton(onClick={controller.stopGame()},enabled=state.connected && !state.busy) {Text("停止")}
                }
                state.game?.let { g ->
                    Text("${if(g.finished) "完成" else if(g.running) "进行中" else "未运行"} · ${g.index+1}/${g.count}")
                    Text("目标 MIDI ${g.target} · 下一音 ${g.preview ?: "结束"} · 距目标 ${g.ticksToTarget} tick")
                    Text("正确 ${g.hits} · 错误 ${g.wrong} · 漏音 ${g.missed}")
                    if(g.fault!=0) Text(when(g.fault) {1->"曲谱不可用";2->"目标音不在当前12键映射中";else->"目标过密，判定窗口重叠"})
                }
            }
            1 -> {
                Button(onClick={controller.changeMode(1)},enabled=state.connected && !state.busy) {Text("启用手机琴键")}
                Text("蓝牙实时控制 FPGA 发声；力度固定96。默认8键为一个八度的白键。")
                Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick={controller.leavePerformance();base=(base-12).coerceAtLeast(24)}) {Text("低八度")}
                    OutlinedButton(onClick={controller.leavePerformance();base=(base+12).coerceAtMost(84)}) {Text("高八度")}
                }
                Text("起始 MIDI $base；换八度后需重新启用。实际可用音域仍需板上确认。")
                val offsets=listOf(0,2,4,5,7,9,11,12)
                offsets.chunked(4).forEachIndexed { row,group ->
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                        group.forEachIndexed { col,offset ->
                            val slot=row*4+col;val pitch=base+offset
                            Surface(Modifier.weight(1f).height(90.dp).pointerInput(controller,pitch,state.mode,state.busy,state.connected) {
                                detectTapGestures(onPress={
                                    if(state.mode==1 && state.connected && !state.busy) {
                                        controller.press(slot,pitch)
                                        try { tryAwaitRelease() } finally { controller.release(slot) }
                                    }
                                })
                            },color=if(state.mode==1) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant) {
                                Text("$pitch",Modifier.padding(16.dp))
                            }
                        }
                    }
                }
            }
            2 -> {
                Button(onClick={controller.changeMode(2)},enabled=state.connected && !state.busy) {Text("启用鼓垫")}
                Text("实体键0/1/2也可触发；不同鼓种可叠加，同鼓重击重触发。")
                listOf("底鼓","军鼓","闭镲").forEachIndexed { id,name ->
                    Button(onClick={controller.drum(id)},enabled=state.connected && !state.busy && state.mode==2,modifier=Modifier.fillMaxWidth().height(64.dp)) {Text(name)}
                }
            }
        }
        OutlinedButton(onClick={controller.leavePerformance()},enabled=state.connected) {Text("全部停止 / 返回普通模式")}
    }
}
