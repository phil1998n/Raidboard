// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import io.github.phil1998n.raidboard.domain.History
import io.github.phil1998n.raidboard.domain.forecasts
import java.time.Duration
import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

/** Wann der Platz ausgeht, und vor allem, wann die App nichts dazu sagt. */
class ForecastTest {
    private val now = Instant.parse("2026-12-25T12:00:00Z")
    private val perDay = 8

    /** [days] Tage im Raster von drei Stunden, der letzte Wert ist gerade eben. */
    private fun history(days: Int, name: String = "use:array", value: (Double) -> Double?): History {
        val count = days * perDay
        return History(now.minus(Duration.ofHours(3L * (count - 1))), 3 * 3600, mapOf(name to List(count) { value(it.toDouble() / perDay) }))
    }

    private fun forecast(history: History) = forecasts(history, now).singleOrNull()

    @Test fun plentyOfSpaceIsNeverMentioned() {
        assertNull("20 TB mit 16 TB frei, auch bei schnellem Wachstum", forecast(history(28) { 6 + it / 2 }))
        assertNull("halb voll und voll in gut drei Monaten", forecast(history(28) { 45 + it / 2 }))
        assertNull("voll, aber gleichbleibend", forecast(history(28) { 92.0 }))
        assertNull("85 % und voll erst in Jahren", forecast(history(56) { 84 + it * .02 }))
        assertNull("leert sich", forecast(history(28) { 95 - it / 2 }))
    }

    @Test fun namesWhatReallyRunsOut() {
        val soon = forecast(history(28) { 82 + it * .25 })!!
        assertTrue(soon.isArray)
        assertEquals(89.0, soon.usedPercent, .5)
        assertEquals(44.0, soon.days, 3.0)
        assertEquals("ab 60 %, wenn es in unter drei Monaten voll ist", 58.0, forecast(history(28) { 57 + it * .5 })!!.days, 3.0)
        val several = History(now.minus(Duration.ofDays(10)), 86_400, mapOf(
            "use:array" to List(11) { 85 + it * .5 }, "use:cache" to List(11) { 90 + it * .5 }, "temp:cpu" to List(11) { 80 + it.toDouble() },
        ))
        assertEquals("das Dringendste zuerst, und nur Belegung", listOf("cache", "array"), forecasts(several, now).map { it.name })
    }

    @Test fun oneOffCopiesAndCleanupsAreNoTrend() {
        assertNull("einmal viel kopiert", forecast(history(28) { if (it < 20) 78.0 else 90.0 }))
        assertNull("gewachsen, dann aufgeräumt und seitdem weniger", forecast(history(28) { if (it < 18) 75 + it else 85 - (it - 18) / 2 }))
        assertNotNull("ein Aufräumen zwischendurch ändert den Trend nicht", forecast(history(28) { 80 + it * .6 - if (it > 5) 2 else 0 }))
        assertNotNull("tägliches Auf und Ab durch den Mover", forecast(history(28) { 80 + it * .5 + if ((it * perDay).toInt() % perDay < 3) 4 else 0 }))
    }

    @Test fun tooLittleOrOldHistorySaysNothing() {
        assertNull(forecast(history(5) { 85 + it }))
        assertNull("der Server war lange aus", forecasts(history(28) { 82 + it * .25 }, now.plus(Duration.ofDays(5))).singleOrNull())
        assertNull(forecast(history(28) { null }))
        assertNull(forecasts(History(now, 10_800, emptyMap()), now).singleOrNull())
        assertNotNull("Lücken stören nicht", forecast(history(28) { if (it.toInt() % 3 == 0) null else 82 + it * .25 }))
        assertNull("nur Anfang und Ende gemessen", forecast(history(28) { if (it in 2.0..26.0) null else 82 + it * .25 }))
    }

    @Test fun aFullArrayIsFullNow() {
        assertEquals(0.0, forecast(history(28) { (90 + it * .5).coerceAtMost(100.0) })!!.days, 1.0)
    }
}
