package com.wuxianqin.app.features

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** 滚动钢琴键盘：黑白键齐全，八根手指各占一个远程槽。
 *
 *  槽由 FeatureController.pressFree 自动分配，不是“一个键对应一个固定槽”。
 *  板上只认绝对音高（XN,slot,pitch,velocity），没有“基准音”这个概念，
 *  所以换音区不需要重新启用模式，也不会打断正在响的音。
 *
 *  八度数按可用宽度自动选：竖屏一个八度（每键约 50dp，好按），
 *  横屏两个到三个。再宽也受 MIDI 0..127 限制。
 */

private val BLACK_PITCH_CLASSES = setOf(1, 3, 6, 8, 10)
private val NOTE_NAMES = arrayOf("C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B")

private fun pitchClass(midi: Int) = ((midi % 12) + 12) % 12
private fun isBlack(midi: Int) = pitchClass(midi) in BLACK_PITCH_CLASSES
private fun noteLabel(midi: Int) = NOTE_NAMES[pitchClass(midi)] + (midi / 12 - 1)

private fun octavesFor(width: Dp): Int = when {
    width >= 620.dp -> 3
    width >= 400.dp -> 2
    else -> 1
}

@Composable
fun PianoKeyboard(
    controller: FeatureController,
    enabled: Boolean,
    baseMidi: Int,
    modifier: Modifier = Modifier
) {
    BoxWithConstraints(modifier.fillMaxWidth().height(170.dp)) {
        val octaves = octavesFor(maxWidth)
        // baseMidi 应当是 C（12 的倍数）；这里再夹一次，保证 high 不超过 127。
        val low = (baseMidi / 12) * 12
        val high = minOf(low + octaves * 12 - 1, 127)
        val whites = (low..high).filter { !isBlack(it) }
        // 每个黑键紧贴在它下方那个白键的右边界上，所以先找出下方白键的序号。
        val blacks = (low..high).filter { isBlack(it) }.map { m -> m to whites.indexOf(m - 1) }
        val whiteWidth = maxWidth / whites.size

        Row(Modifier.fillMaxSize()) {
            whites.forEach { m ->
                PianoKey(m, controller, enabled, black = false,
                    modifier = Modifier.weight(1f).fillMaxHeight())
            }
        }
        // 黑键排在白键之后，叠在上层；触摸也优先落到黑键。
        blacks.forEach { (m, idx) ->
            if (idx >= 0) {
                PianoKey(m, controller, enabled, black = true,
                    modifier = Modifier
                        .offset(x = whiteWidth * (idx + 0.68f), y = 0.dp)
                        .width(whiteWidth * 0.64f)
                        .height(104.dp))
            }
        }
    }
}

@Composable
private fun PianoKey(
    midi: Int,
    controller: FeatureController,
    enabled: Boolean,
    black: Boolean,
    modifier: Modifier
) {
    val background = when {
        !enabled -> Color(0xFFD8D8D8)
        black -> Color(0xFF1E1E1E)
        else -> Color(0xFFFAFAFA)
    }
    Box(
        modifier
            .clip(RoundedCornerShape(bottomStart = 3.dp, bottomEnd = 3.dp))
            .background(background)
            .border(0.5.dp, Color(0xFF7A7A7A))
            .pointerInput(controller, midi, enabled) {
                detectTapGestures(onPress = {
                    if (enabled) {
                        val slot = controller.pressFree(midi)
                        if (slot >= 0) {
                            // tryAwaitRelease 在音区变化、模式切换或页面离开时会被取消，
                            // finally 保证那个槽一定被松开，不会留下挂着的音。
                            try { tryAwaitRelease() } finally { controller.release(slot) }
                        }
                    }
                })
            },
        contentAlignment = Alignment.BottomCenter
    ) {
        if (!black) {
            Text(noteLabel(midi), fontSize = 9.sp, color = Color(0xFF555555),
                modifier = Modifier.padding(bottom = 5.dp))
        }
    }
}
