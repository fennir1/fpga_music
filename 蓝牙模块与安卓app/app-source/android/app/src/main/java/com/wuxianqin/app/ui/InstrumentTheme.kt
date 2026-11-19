package com.wuxianqin.app.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

object InstrumentColors {
    val Background = Color(0xFF191B1E)
    val Surface = Color(0xFF25282D)
    val Amber = Color(0xFFE8B15B)
    val Ivory = Color(0xFFF0EBDF)
    val Muted = Color(0xFFB7B9BF)
    val Line = Color(0xFF45494F)
}

@Composable
fun InstrumentTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = darkColorScheme(
        primary = InstrumentColors.Amber,
        onPrimary = Color(0xFF261D10),
        primaryContainer = Color(0xFF473720),
        onPrimaryContainer = Color(0xFFFFD99C),
        secondary = Color(0xFFCFBEA5),
        background = InstrumentColors.Background,
        onBackground = InstrumentColors.Ivory,
        surface = InstrumentColors.Surface,
        onSurface = InstrumentColors.Ivory,
        surfaceVariant = Color(0xFF30343A),
        onSurfaceVariant = InstrumentColors.Muted,
        outline = InstrumentColors.Line,
        error = Color(0xFFFFB4A9)
    ), content = content)
}

@Composable
internal fun ConsoleSection(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Medium)
        content()
    }
}

/** Unknown is explicit: an unqueried board setting must never look like a confirmed zero. */
@Composable
internal fun SettingSwitch(label: String, value: Int?, enabled: Boolean, change: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
            Text(label)
            if (value == null) Text("尚未设置", style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Switch(checked = value == 1, onCheckedChange = { change(if (it) 1 else 0) }, enabled = enabled)
    }
}

@Composable
internal fun ConsoleChoices(
    options: List<Pair<Int, String>>, selected: Int?, enabled: Boolean,
    columns: Int = 3, choose: (Int) -> Unit
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        options.chunked(columns).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                row.forEach { (value, label) ->
                    FilterChip(selected = selected == value, onClick = { choose(value) }, enabled = enabled,
                        label = { Text(label, style = MaterialTheme.typography.labelLarge) },
                        modifier = Modifier.weight(1f))
                }
                repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}
