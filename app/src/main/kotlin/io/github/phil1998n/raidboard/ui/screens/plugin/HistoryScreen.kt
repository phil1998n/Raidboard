// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.plugin

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitHorizontalTouchSlopOrCancellation
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.History
import io.github.phil1998n.raidboard.domain.HistorySpan
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt

/** Was der Verlauf zeigt. Der Name einer Reihe ist [key] oder beginnt damit, dann folgt etwa der Name der Platte. */
private enum class Measure(val title: Int, val key: String, val unit: String) {
    CPU(R.string.cpu, "cpu", "%"), RAM(R.string.ram, "ram", "%"), CPU_TEMPERATURE(R.string.history_cpu_temperature, "cpuTemp", "°C"),
    DISK_TEMPERATURE(R.string.history_disk_temperature, "temp:", "°C"), USED(R.string.history_used, "use:", "%"),
    GPU(R.string.history_gpu, "gpuLoad:", "%"), GPU_TEMPERATURE(R.string.history_gpu_temperature, "gpuTemp:", "°C");

    fun names(history: History) = if (key.endsWith(':')) history.series.keys.filter { it.startsWith(key) } else listOf(key).filter { it in history.series }
}

/** Jede Messgröße hat ihr eigenes Bild und darin nur eine Linie. So braucht es keine Farben zum Unterscheiden. */
@Composable
fun HistoryScreen(
    span: HistorySpan, onSpan: (HistorySpan) -> Unit, section: Section<History?>, onBack: () -> Unit, onRetry: () -> Unit, onCheckCertificate: (ApiFailure) -> Unit,
) = ScreenList {
    block("header") { SubpageHeader(stringResource(R.string.history), onBack) }
    block("span") {
        Tabs(
            listOf(stringResource(R.string.history_day), stringResource(R.string.history_week), stringResource(R.string.history_weeks)), span.ordinal,
            { onSpan(HistorySpan.entries[it]) },
        )
    }
    val history = section.data
    block("state") {
        SectionContent(section, onRetry, onCheckCertificate) { data ->
            if (data == null || data.series.isEmpty()) MessageCard(R.drawable.ic_chart_line, null, stringResource(R.string.history_empty))
        }
    }
    if (history != null) Measure.entries.forEach { measure ->
        val names = measure.names(history)
        if (names.isNotEmpty()) block(measure.name) { MeasureCard(measure, names, history, span) }
    }
}

@Composable
private fun MeasureCard(measure: Measure, names: List<String>, history: History, span: HistorySpan) = RaidCard(gap = 14.dp) {
    var chosen by rememberSaveable { mutableStateOf<String?>(null) }
    val name = chosen?.takeIf { it in names } ?: names.first()
    val values = history.series[name].orEmpty()
    var picked by remember(name, span) { mutableStateOf<Int?>(null) }
    val shown = picked?.takeIf { it in values.indices } ?: values.indexOfLast { it != null }
    val title = stringResource(measure.title)
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.Bottom) {
        Text(title, Modifier.weight(1f), color = Raid.colors.muted, style = MaterialTheme.typography.labelMedium)
        Muted(pointText(history.timeAt(shown), span))
    }
    Text(values[shown]?.let { valueText(it, measure) } ?: stringResource(R.string.history_gap), style = MaterialTheme.typography.headlineMedium)
    if (names.size > 1) Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
        names.forEach { ChoiceChip(seriesLabel(it.removePrefix(measure.key), measure), it == name) { chosen = it } }
    }
    val known = values.filterNotNull()
    val summary = listOf(R.string.history_lowest to known.min(), R.string.history_average to known.average(), R.string.history_highest to known.max())
        .map { (label, value) -> stringResource(label) to valueText(value, measure) }
    val description = title + ", " + summary.joinToString { (label, value) -> "$label $value" }
    Chart(values, if (measure.unit == "%") 0.0..100.0 else rangeOf(known), measure.unit, picked, { picked = it }, axisTexts(history, values.size, span), Modifier.semantics { contentDescription = description })
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
        summary.forEach { (label, value) -> Fact(label, value, Modifier.weight(1f)) }
    }
}

@Composable
private fun seriesLabel(name: String, measure: Measure) = when {
    measure == Measure.GPU || measure == Measure.GPU_TEMPERATURE -> stringResource(R.string.history_gpu_number, (name.toIntOrNull() ?: 0) + 1)
    name == "array" -> stringResource(R.string.array)
    else -> diskLabel(name)
}

@Composable
private fun valueText(value: Double, measure: Measure) = if (measure.unit == "%") percentText(value) else String.format(currentLocale(), "%.0f °C", value)

/** Bei Temperaturen zählen die Unterschiede, deshalb beginnt die Achse nicht bei null. */
internal fun rangeOf(values: List<Double>): ClosedFloatingPointRange<Double> {
    val low = floor((values.min() - 2) / 10) * 10
    val high = ceil((values.max() + 2) / 10) * 10
    return low..maxOf(high, low + 20)
}

@Composable
private fun pointText(at: Instant, span: HistorySpan): String {
    val local = at.atZone(ZoneId.systemDefault())
    val locale = currentLocale()
    val time = local.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale))
    return if (span == HistorySpan.DAY) time else local.format(DateTimeFormatter.ofPattern("EEE d. MMM", locale)) + ", " + time
}

@Composable
private fun axisTexts(history: History, count: Int, span: HistorySpan): List<String> {
    val locale = currentLocale()
    val format = when (span) {
        HistorySpan.DAY -> DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale)
        HistorySpan.WEEK -> DateTimeFormatter.ofPattern("EEE", locale)
        HistorySpan.WEEKS -> DateTimeFormatter.ofPattern("d. MMM", locale)
    }
    return listOf(0, count / 2, count - 1).map { history.timeAt(it).atZone(ZoneId.systemDefault()).format(format) }
}

/** Antippen oder waagerecht ziehen zeigt den Wert an dieser Stelle. Senkrecht rollt die Seite wie gewohnt. */
@Composable
private fun Chart(
    values: List<Double?>, range: ClosedFloatingPointRange<Double>, unit: String, picked: Int?, onPick: (Int) -> Unit, times: List<String>, modifier: Modifier,
) {
    val measurer = rememberTextMeasurer()
    val small = MaterialTheme.typography.bodySmall
    val (line, grid, muted) = Triple(Raid.colors.text, Raid.colors.track, Raid.colors.muted)
    val pick by rememberUpdatedState(onPick)
    val steps = listOf(range.start, (range.start + range.endInclusive) / 2, range.endInclusive)
    val scale = remember(range, unit, small) { steps.map { measurer.measure("${it.toInt()} $unit", small) } }
    // Die Beschriftung hat ihren eigenen Rand, sonst liefe die Linie hindurch.
    val left = scale.maxOf { it.size.width } + with(LocalDensity.current) { 10.dp.toPx() }
    Canvas(
        modifier.fillMaxWidth().height(170.dp).pointerInput(values.size, left) {
            fun indexAt(x: Float) = ((x - left) / (size.width - left) * (values.size - 1)).roundToInt().coerceIn(0, values.size - 1)
            awaitEachGesture {
                val down = awaitFirstDown()
                val drag = awaitHorizontalTouchSlopOrCancellation(down.id) { change, _ -> change.consume() }
                if (drag == null) {
                    // Losgelassen, ohne zu ziehen: ein Tipp. Beim Rollen der Seite nimmt die Liste die Geste vorher an sich.
                    if (currentEvent.changes.none { it.pressed || it.isConsumed }) pick(indexAt(down.position.x))
                } else {
                    pick(indexAt(drag.position.x))
                    horizontalDrag(drag.id) { change ->
                        change.consume()
                        pick(indexAt(change.position.x))
                    }
                }
            }
        },
    ) {
        val labels = times.map { measurer.measure(it, small) }
        val bottom = size.height - labels.maxOf { it.size.height } - 6.dp.toPx()
        val top = scale.first().size.height / 2f
        fun y(value: Double) = (bottom - (value - range.start) / (range.endInclusive - range.start) * (bottom - top)).toFloat().coerceIn(top, bottom)
        fun x(index: Int) = if (values.size < 2) left else left + (size.width - left) * index / (values.size - 1)
        steps.forEachIndexed { index, value ->
            drawLine(grid, Offset(left, y(value)), Offset(size.width, y(value)), 1.dp.toPx())
            drawText(scale[index], muted, Offset(left - 10.dp.toPx() - scale[index].size.width, y(value) - scale[index].size.height / 2f))
        }
        labels.forEachIndexed { index, text -> drawText(text, muted, Offset(left + (size.width - left - text.size.width) * index / 2f, size.height - text.size.height)) }
        drawValues(values, ::x, ::y, line)
        val value = picked?.let(values::getOrNull)
        if (picked != null) drawLine(muted, Offset(x(picked), top), Offset(x(picked), bottom), 1.dp.toPx())
        if (picked != null && value != null) {
            drawCircle(line, 7.dp.toPx(), Offset(x(picked), y(value)))
            drawCircle(Orange, 5.dp.toPx(), Offset(x(picked), y(value)))
        }
    }
}

/** Lücken bleiben Lücken. Ein einzelner Wert dazwischen wäre als Linie nicht zu sehen und wird ein Punkt. */
private fun DrawScope.drawValues(values: List<Double?>, x: (Int) -> Float, y: (Double) -> Float, color: androidx.compose.ui.graphics.Color) {
    val path = Path()
    var started = false
    values.forEachIndexed { index, value ->
        when {
            value == null -> started = false
            started -> path.lineTo(x(index), y(value))
            values.getOrNull(index + 1) == null -> drawCircle(color, 1.5.dp.toPx(), Offset(x(index), y(value)))
            else -> {
                path.moveTo(x(index), y(value))
                started = true
            }
        }
    }
    drawPath(path, color, style = Stroke(2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
}
