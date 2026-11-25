package com.wuxianqin.app.features

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import android.graphics.Paint
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.wuxianqin.app.ui.InstrumentColors

private data class PianoSession(val controller: FeatureController, val layout: PianoLayout)
private val LocalPianoLauncher = staticCompositionLocalOf<(FeatureController, PianoLayout) -> Unit> {
    { _, _ -> error("RemotePianoPage must be inside PianoPerformanceHost") }
}

/** Root-level surface uses the Activity's live constraints after rotation, with no second window. */
@Composable
internal fun PianoPerformanceHost(content: @Composable () -> Unit) {
    var session by remember { mutableStateOf<PianoSession?>(null) }
    CompositionLocalProvider(LocalPianoLauncher provides { controller, layout -> session = PianoSession(controller, layout) }) {
        Box(Modifier.fillMaxSize()) {
            // Keep preparation/navigation state alive, while removing it from accessibility during play.
            Box(Modifier.fillMaxSize().then(if (session != null) Modifier.clearAndSetSemantics { } else Modifier)) {
                content()
            }
            session?.let { current ->
                FullScreenPiano(current.controller, current.layout) {
                    session = null
                    current.controller.leavePerformance()
                }
            }
        }
    }
}

/** Preparation is embedded in 演奏; the playing surface is hosted above the entire app. */
@Composable
fun RemotePianoPage(controller: FeatureController) {
    val state by controller.state.collectAsState()
    var base by rememberSaveable { mutableIntStateOf(48) }
    var octaves by rememberSaveable { mutableIntStateOf(2) }
    var enterRequested by remember { mutableStateOf(false) }
    val openPiano = LocalPianoLauncher.current
    val layout = remember(base, octaves) { PianoLayout(base, octaves) }

    LaunchedEffect(enterRequested, state.mode, state.busy, state.connected) {
        if (!state.connected) enterRequested = false
        else if (enterRequested && !state.busy) {
            enterRequested = false
            if (state.mode == 1) openPiano(controller, layout)
        }
    }

    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        Text("远程弹奏", style = MaterialTheme.typography.titleLarge)
        Text("显示范围", style = MaterialTheme.typography.labelLarge)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(1 to "一个八度", 2 to "两个八度").forEach { (count, label) ->
                FilterChip(selected = octaves == count, onClick = { octaves = count },
                    enabled = !state.busy, label = { Text(label) }, modifier = Modifier.weight(1f))
            }
        }
        Text("演奏音域", style = MaterialTheme.typography.labelLarge)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween) {
            OutlinedButton(onClick = { base -= 12 }, enabled = base > 24 && !state.busy,
                contentPadding = PaddingValues(0.dp), modifier = Modifier.size(48.dp)
                    .semantics { contentDescription = "降低一个八度" }) { Text("‹", style = MaterialTheme.typography.headlineSmall) }
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(layout.rangeLabel, style = MaterialTheme.typography.titleLarge)
                Text("${layout.keyCount} 个琴键 · 含黑键", style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            OutlinedButton(onClick = { base += 12 }, enabled = base < 84 && !state.busy,
                contentPadding = PaddingValues(0.dp), modifier = Modifier.size(48.dp)
                    .semantics { contentDescription = "升高一个八度" }) { Text("›", style = MaterialTheme.typography.headlineSmall) }
        }
        PianoKeyboard(layout, enabled = false, onPress = { null }, onRelease = {},
            modifier = Modifier.fillMaxWidth().height(58.dp), showLabels = false)
        Text("进入后，实体琴键暂停发声。", style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        Button(onClick = { enterRequested = true; controller.changeMode(1) },
            enabled = state.connected && !state.busy && !enterRequested,
            modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
            Text(if (enterRequested || state.busy) "正在进入…" else "进入演奏")
        }
        Text("横屏全屏键盘 · 多指演奏 · 起音力度固定 96", style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun FullScreenPiano(controller: FeatureController, initialLayout: PianoLayout, exit: () -> Unit) {
    val state by controller.state.collectAsState()
    var octaves by remember(initialLayout) { mutableIntStateOf(initialLayout.octaves) }
    val layout = remember(initialLayout.baseNote, octaves) { PianoLayout(initialLayout.baseNote, octaves) }
    LaunchedEffect(state.connected, state.mode, state.busy) {
        if (!state.connected || (state.mode != 1 && !state.busy)) exit()
    }
    val activity = LocalContext.current.findActivity()
    val view = LocalView.current
    val window = activity?.window
    DisposableEffect(activity, window) {
        val previousOrientation = activity?.requestedOrientation
        activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        window?.let { WindowCompat.setDecorFitsSystemWindows(it, false) }
        val bars = window?.let { WindowCompat.getInsetsController(it, view) }
        bars?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        bars?.hide(WindowInsetsCompat.Type.systemBars())
        onDispose {
            controller.releaseAllNotes()
            bars?.show(WindowInsetsCompat.Type.systemBars())
            window?.let { WindowCompat.setDecorFitsSystemWindows(it, true) }
            if (previousOrientation != null) activity.requestedOrientation = previousOrientation
        }
    }
    var menu by remember { mutableStateOf(false) }
    var reset by remember { mutableIntStateOf(0) }
    BackHandler { if (menu) menu = false else exit() }
    Surface(Modifier.fillMaxSize().testTag("piano-fullscreen").clickable(
        interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = {}
    ), color = InstrumentColors.Background) {
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.displayCutout)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(layout.rangeLabel, style = MaterialTheme.typography.labelLarge)
                Spacer(Modifier.weight(1f))
                if (!state.connected || state.busy || state.mode != 1) {
                    Text("演奏已暂停", style = MaterialTheme.typography.bodySmall)
                }
                TextButton(onClick = {
                    controller.releaseAllNotes(); reset++; menu = !menu
                }) { Text(if (menu) "收起菜单" else "菜单") }
            }
            if (menu) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    listOf(1 to "大键 · 一个八度", 2 to "宽音域 · 两个八度").forEach { (count, label) ->
                        FilterChip(selected = octaves == count, onClick = {
                            controller.releaseAllNotes(); reset++; octaves = count
                        }, label = { Text(label) }, modifier = Modifier.weight(1f))
                    }
                }
                Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(onClick = { controller.releaseAllNotes(); reset++; menu = false }) {
                        Text("全部止音")
                    }
                    Button(onClick = exit) { Text("退出演奏") }
                    Text("返回准备页可调整音域", Modifier.weight(1f).align(Alignment.CenterVertically),
                        style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
            PianoKeyboard(layout,
                enabled = state.connected && !state.busy && state.mode == 1 && !menu,
                onPress = controller::pressFree, onRelease = controller::release,
                reset = reset, modifier = Modifier.fillMaxWidth().weight(1f).testTag("piano-keys"))
        }
    }
}

private tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}

private data class TouchNote(val slot: Int, val pitch: Int)

@Composable
private fun PianoKeyboard(
    layout: PianoLayout, enabled: Boolean,
    onPress: (Int) -> Int?, onRelease: (Int) -> Unit,
    modifier: Modifier = Modifier, reset: Int = 0, showLabels: Boolean = true
) {
    val press by rememberUpdatedState(onPress)
    val release by rememberUpdatedState(onRelease)
    val active = remember { mutableStateMapOf<Long, TouchNote>() }
    val whiteKeys = remember(layout) { layout.whiteKeys() }
    val blackKeys = remember(layout) { layout.blackKeys() }
    val labelSize = with(LocalDensity.current) { 12.sp.toPx() }
    val paint = remember { Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER } }
    Canvas(modifier.semantics {
        contentDescription = "钢琴键盘，${layout.rangeLabel}，${layout.keyCount} 个黑白键"
    }.pointerInput(layout, enabled, reset) {
        if (!enabled) return@pointerInput
        awaitEachGesture {
            val ignored = mutableSetOf<Long>()
            try {
                do {
                    val event = awaitPointerEvent()
                    event.changes.forEach { change ->
                        val id = change.id.value
                        val previous = active[id]
                        val pitch = if (change.pressed && size.width > 0 && size.height > 0)
                            layout.hit(change.position.x / size.width, change.position.y / size.height) else null
                        if (!change.pressed) ignored.remove(id)
                        if (previous?.pitch != pitch) {
                            if (previous != null) { release(previous.slot); active.remove(id) }
                            if (pitch != null && id !in ignored) {
                                val slot = press(pitch)
                                if (slot != null) active[id] = TouchNote(slot, pitch)
                                else ignored += id // A full bank must not steal a note or start this touch later.
                            }
                        }
                        change.consume()
                    }
                } while (event.changes.any { it.pressed })
            } finally {
                active.values.toList().forEach { release(it.slot) }
                active.clear()
            }
        }
    }) {
        val held = active.values.map { it.pitch }.toSet()
        drawRect(InstrumentColors.Background)
        whiteKeys.forEach { key ->
            drawRect(if (key.pitch in held) InstrumentColors.Amber else InstrumentColors.Ivory,
                topLeft = Offset(key.left * size.width + 1f, 0f),
                size = Size((key.width * size.width - 2f).coerceAtLeast(0f), size.height))
        }
        blackKeys.forEach { key ->
            drawRect(if (key.pitch in held) Color(0xFFAA7B36) else Color(0xFF25282D),
                topLeft = Offset(key.left * size.width, 0f),
                size = Size(key.width * size.width, key.height * size.height))
        }
        if (showLabels) drawIntoCanvas { canvas ->
            paint.textSize = labelSize
            paint.color = android.graphics.Color.rgb(87, 83, 76)
            whiteKeys.forEach { key ->
                // At narrow physical widths keep C labels, without shrinking text below legibility.
                if (key.width * size.width >= labelSize * 2.5f || key.pitch % 12 == 0) {
                    canvas.nativeCanvas.drawText(PianoLayout.noteName(key.pitch),
                        (key.left + key.width / 2f) * size.width,
                        size.height - labelSize, paint)
                }
            }
        }
    }
}
