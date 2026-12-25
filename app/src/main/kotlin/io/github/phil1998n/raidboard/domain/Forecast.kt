// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

import java.time.Duration
import java.time.Instant

/** In [days] Tagen ist [name] voll, wenn es so weitergeht. [name] ist `array` oder ein Pool. */
data class Forecast(val name: String, val usedPercent: Double, val days: Double) {
    val isArray: Boolean get() = name == "array"
}

private const val PREFIX = "use:"
/** Weniger Verlauf sagt nichts: Ein einzelner großer Kopiervorgang sähe wie ein Trend aus. */
private const val LEAST_DAYS = 7
private const val MOST_DAYS = 28
/** Schwankungen unter einem Prozentpunkt im Zeitraum sind kein Wachstum. */
private const val LEAST_GROWTH = 1.0

/**
 * Nennt nur, was wirklich knapp wird: ab 80 % belegt, wenn es in einem Jahr voll wäre, darunter erst ab 60 % und bei
 * weniger als drei Monaten. Von 20 TB mit 16 TB frei ist also nie die Rede.
 */
fun forecasts(history: History, now: Instant): List<Forecast> = history.series.filterKeys { it.startsWith(PREFIX) }
    .mapNotNull { (key, values) -> forecast(key.removePrefix(PREFIX), history, values, now) }.sortedBy { it.days }

private fun forecast(name: String, history: History, values: List<Double?>, now: Instant): Forecast? {
    // Ein Wert je Tag, der mittlere. So fällt nicht ins Gewicht, wann am Tag der Mover läuft.
    val days = values.withIndex().mapNotNull { (index, value) -> value?.let { Duration.between(history.timeAt(index), now).toHours() / 24 to it } }
        .filter { it.first in 0..MOST_DAYS }.groupBy({ it.first }, { it.second }).mapValues { (_, day) -> day.sorted()[day.size / 2] }.toList().sortedByDescending { it.first }
    if (days.size < LEAST_DAYS || days.last().first > 2 || days.first().first - days.last().first < LEAST_DAYS - 1) return null
    // Der mittlere Anstieg aller Paare. Ein einmaliges Aufräumen oder Kopieren verschiebt ihn kaum.
    fun slope(points: List<Pair<Long, Double>>) = points.flatMapIndexed { index, (age, value) -> points.drop(index + 1).map { (later, next) -> (next - value) / (age - later) } }
        .sorted().let { it[it.size / 2] }
    val perDay = slope(days)
    val used = days.last().second
    if (perDay * (days.first().first - days.last().first) < LEAST_GROWTH || slope(days.takeLast(LEAST_DAYS)) < 0) return null
    val left = ((100 - used) / perDay).coerceAtLeast(0.0)
    return Forecast(name, used, left).takeIf { used >= 80 && left <= 365 || used >= 60 && left < 91 }
}
