// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import io.github.phil1998n.raidboard.domain.TemperatureReading
import io.github.phil1998n.raidboard.domain.TemperatureReading.Kind
import io.github.phil1998n.raidboard.domain.TemperatureReading.Level
import io.github.phil1998n.raidboard.ui.screens.overview.summarize
import org.junit.Assert.assertEquals
import org.junit.Test

class TemperatureSummaryTest {
    private fun reading(name: String, celsius: Double, kind: Kind, level: Level = Level.NORMAL) =
        TemperatureReading(name, name, celsius, level, kind)

    private fun names(vararg readings: TemperatureReading) = summarize(readings.toList()).map { it.name }

    @Test fun showsOneValuePerKindAndLeavesDrivesToStorage() = assertEquals(
        listOf("Tctl", "edge", "temp3"),
        names(
            reading("temp1", 25.0, Kind.BOARD), reading("temp3", 39.0, Kind.BOARD), reading("Composite", 61.0, Kind.DRIVE, Level.WARNING),
            reading("edge", 47.0, Kind.GPU), reading("Tccd1", 44.0, Kind.CPU), reading("Tctl", 50.0, Kind.CPU), reading("x", 30.0, Kind.OTHER),
        ),
    )

    @Test fun aReportedProblemWinsOverAHigherValue() =
        assertEquals(listOf("b"), names(reading("a", 60.0, Kind.CPU), reading("b", 55.0, Kind.CPU, Level.CRITICAL)))

    @Test fun unknownSensorsOnlyAppearWhenTheyMatter() {
        val cpu = reading("cpu", 50.0, Kind.CPU)
        assertEquals(listOf("cpu", "x"), names(cpu, reading("x", 70.0, Kind.OTHER, Level.WARNING)))
        assertEquals(listOf("x"), names(reading("x", 30.0, Kind.OTHER)))
    }
}
