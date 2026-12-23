// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import android.content.res.Resources
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.Container
import io.github.phil1998n.raidboard.domain.ContainerState
import io.github.phil1998n.raidboard.domain.Disk
import java.time.Duration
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
    // „12 TB“ statt „12,0 TB“, aber „23,8 TB“.
    val digits = if (unit >= 2 && value < 100 && Math.round(value * 10) % 10 != 0L) 1 else 0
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
fun dateText(instant: Instant?): String = instant?.let {
    DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)
        .withLocale(currentLocale()).withZone(ZoneId.systemDefault()).format(it)
} ?: stringResource(R.string.unknown)

@Composable
fun timeText(instant: Instant?): String = instant?.let {
    DateTimeFormatter.ofLocalizedTime(FormatStyle.MEDIUM)
        .withLocale(currentLocale()).withZone(ZoneId.systemDefault()).format(it)
} ?: stringResource(R.string.unknown)

/** Heute nur die Uhrzeit, sonst mit Datum. */
@Composable
fun recentText(instant: Instant): String {
    val zone = ZoneId.systemDefault()
    return if (instant.atZone(zone).toLocalDate() == Instant.now().atZone(zone).toLocalDate()) {
        DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(currentLocale()).withZone(zone).format(instant)
    } else dateTimeText(instant)
}

@Composable
fun currentLocale(): Locale = LocalConfiguration.current.locales[0]

/** „23 Tagen“, passend zu „läuft seit …“. */
@Composable
fun durationText(duration: Duration): String = when {
    duration.toDays() >= 1 -> pluralStringResource(R.plurals.uptime_days, duration.toDays().toInt(), duration.toDays().toInt())
    duration.toHours() >= 1 -> pluralStringResource(R.plurals.uptime_hours, duration.toHours().toInt(), duration.toHours().toInt())
    duration.toMinutes() >= 1 -> pluralStringResource(R.plurals.uptime_minutes, duration.toMinutes().toInt(), duration.toMinutes().toInt())
    else -> stringResource(R.string.uptime_moment)
}

private val dockerDuration = Regex("(?:Up|Exited \\(\\d+\\)) (?:About |Less than )?(an?|\\d+) (second|minute|hour|day|week|month|year)s?")

/** Übersetzt Dockers „Up 3 days“. Unbekannte Texte ergeben nur den Zustand. */
@Composable
fun containerStateText(container: Container): String {
    val state = stringResource(
        when (container.state) {
            ContainerState.RUNNING -> R.string.state_running
            ContainerState.PAUSED -> R.string.state_paused
            ContainerState.STOPPED -> R.string.state_stopped
            ContainerState.UNKNOWN -> R.string.unknown
        },
    )
    val sentence = when (container.state) {
        ContainerState.RUNNING -> R.string.running_for
        ContainerState.STOPPED -> R.string.stopped_for
        else -> return state
    }
    val match = dockerDuration.find(container.statusText) ?: return state
    val (amount, unit) = match.destructured
    val count = amount.toIntOrNull() ?: 1
    val duration = when (unit) {
        "second" -> stringResource(R.string.uptime_moment)
        "minute" -> pluralStringResource(R.plurals.uptime_minutes, count, count)
        "hour" -> pluralStringResource(R.plurals.uptime_hours, count, count)
        "day" -> pluralStringResource(R.plurals.uptime_days, count, count)
        "week" -> pluralStringResource(R.plurals.uptime_weeks, count, count)
        "month" -> pluralStringResource(R.plurals.uptime_months, count, count)
        else -> return state
    }
    return stringResource(sentence, duration)
}

val Container.isUnhealthy: Boolean get() = statusText.contains("(unhealthy)", ignoreCase = true)

private val numberedDisk = Regex("(disk|parity)(\\d*)", RegexOption.IGNORE_CASE)

/** „disk3“ wird zu „Disk 3“. Selbst vergebene Pool-Namen bleiben, wie sie sind. */
@Composable
fun diskLabel(name: String): String = diskLabel(name, LocalResources.current)

fun diskLabel(name: String, resources: Resources): String {
    val (kind, number) = numberedDisk.matchEntire(name)?.destructured ?: return name.replaceFirstChar(Char::titlecase)
    return when {
        kind.equals("disk", ignoreCase = true) -> if (number.isEmpty()) name else resources.getString(R.string.disk_name, number)
        number.isEmpty() -> resources.getString(R.string.parity_disk)
        else -> resources.getString(R.string.parity_disk_n, number)
    }
}

enum class Heat { OK, WARM, HOT }

/** `null`, wenn Temperatur oder Grenzwerte fehlen. Eigene Grenzwerte erfindet die App nicht. */
val Disk.heat: Heat?
    get() {
        val celsius = temperatureCelsius ?: return null
        val critical = criticalTemperatureCelsius
        val warn = warnTemperatureCelsius
        return when {
            critical != null && celsius >= critical -> Heat.HOT
            warn != null && celsius >= warn -> Heat.WARM
            critical == null && warn == null -> null
            else -> Heat.OK
        }
    }

/** Anteil 0 bis 1 oder `null`, wenn der Server nichts meldet. */
val Disk.fill: Float?
    get() {
        val used = usedBytes ?: return null
        val size = sizeBytes?.takeIf { it > 0 } ?: return null
        return (used.toFloat() / size).coerceIn(0f, 1f)
    }

@Composable
fun decimalPercentText(value: Double): String = String.format(currentLocale(), if (value < 10) "%.1f %%" else "%.0f %%", value)
