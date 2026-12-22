package io.github.phil1998n.raidboard.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import io.github.phil1998n.raidboard.R
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

private val units = listOf("B", "KB", "MB", "GB", "TB", "PB")

/** Dezimale Einheiten wie in der WebGUI: 1 TB sind 1000 GB. */
fun formatBytes(bytes: Long, locale: Locale): String {
    var value = bytes.toDouble()
    var unit = 0
    while (value >= 1000 && unit < units.lastIndex) {
        value /= 1000
        unit++
    }
    val digits = if (unit >= 2 && value < 100) 1 else 0
    return String.format(locale, "%.${digits}f %s", value, units[unit])
}

@Composable
fun bytesText(bytes: Long?): String =
    bytes?.let { formatBytes(it, currentLocale()) } ?: stringResource(R.string.unknown)

@Composable
fun percentText(value: Double?): String =
    value?.let { String.format(currentLocale(), "%.0f %%", it) } ?: stringResource(R.string.unknown)

@Composable
fun dateTimeText(instant: Instant?): String = instant?.let {
    DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
        .withLocale(currentLocale()).withZone(ZoneId.systemDefault()).format(it)
} ?: stringResource(R.string.unknown)

@Composable
fun timeText(instant: Instant?): String = instant?.let {
    DateTimeFormatter.ofLocalizedTime(FormatStyle.MEDIUM)
        .withLocale(currentLocale()).withZone(ZoneId.systemDefault()).format(it)
} ?: stringResource(R.string.unknown)

@Composable
fun currentLocale(): Locale = LocalConfiguration.current.locales[0]
