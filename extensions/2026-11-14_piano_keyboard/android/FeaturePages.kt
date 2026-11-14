package com.wuxianqin.app.features

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt

/** Standalone Compose panel, call FeaturePages(controller) from an existing page.
 * Navigation/onStop must ALSO call leavePerformance (see update note).
 *
 * 本文件相对 0.6.0 集成版只改了「手机琴键」这一页（page==1）：
 * 原来的 8 个固定白键换成 PianoKeyboard，音区用滑杆连续调整。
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
                Text("力度固定 96，最多 8 个音同时响。黑白键齐全，可弹 MIDI 0..127 的任意音。")
                Text("当前起始音 C${base/12-1}（MIDI $base）。滑杆换音区不用重新启用。")
                Slider(
                    value = base.toFloat(),
                    onValueChange = { base = ((it / 12f).roundToInt() * 12).coerceIn(12, 84) },
                    valueRange = 12f..84f,
                    steps = 5,
                    enabled = state.connected && !state.busy
                )
                PianoKeyboard(
                    controller = controller,
                    enabled = state.mode == 1 && state.connected && !state.busy,
                    baseMidi = base
                )
                if (state.mode != 1) Text("点上面的「启用手机琴键」后键盘才可弹。")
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
