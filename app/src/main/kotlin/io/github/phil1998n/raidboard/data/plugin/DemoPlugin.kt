// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.plugin

import io.github.phil1998n.raidboard.domain.*
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update

/** Das Plugin des Demo-Servers. Sofortmeldungen gibt es dort nicht, sie kämen von Google. */
class DemoPlugin(private val now: () -> Instant = Instant::now) {
    private val zone = ZoneId.systemDefault()
    private val off = MutableStateFlow(setOf(PluginFeature.DISCOVERY))
    private val plans = MutableStateFlow(
        listOf(
            Plan("00000000000000a1", PlanAction.RESTART, "home-assistant", LocalTime.of(4, 30), setOf(DayOfWeek.MONDAY)),
            Plan("00000000000000a2", PlanAction.STOP, "minecraft", LocalTime.of(23, 0), DayOfWeek.entries.toSet()),
            Plan("00000000000000a3", PlanAction.SHUT_DOWN, "", LocalTime.of(1, 0), setOf(DayOfWeek.SATURDAY, DayOfWeek.SUNDAY), enabled = false),
        ),
    )

    fun status(): PluginStatus {
        val time = now()
        val wave = sin(time.epochSecond / 40.0)
        return PluginStatus(
            version = "2026.12.24", time = time, intervalSeconds = 300,
            features = (PluginFeature.entries - PluginFeature.PUSH).associateWith {
                PluginFeatureState(if (it in off.value) PluginFeatureState.State.OFF else PluginFeatureState.State.OK)
            } + (PluginFeature.PUSH to PluginFeatureState(PluginFeatureState.State.UNAVAILABLE, "demo")),
            updates = PluginUpdates(
                time.minusSeconds(5400),
                listOf(
                    InstalledPlugin("community.applications", "2026.12.01", "2026.12.18"), InstalledPlugin("raidboard", "2026.12.24", null),
                    InstalledPlugin("unassigned.devices", "2026.11.30", null),
                ),
            ),
            fans = listOf(Fan("CPU", 980 + (60 * wave).toInt()), Fan("Gehäuse vorn", 720 + (30 * wave).toInt()), Fan("Gehäuse hinten", 690)),
            gpus = listOf(Gpu("Intel UHD Graphics 770", load = 24 + 14 * wave, watts = 6.4 + 2 * wave)),
            zfs = Zfs(
                listOf(ZfsPool("cache", "ONLINE", 2_000_000_000_000, 812_000_000_000, lastScan = time.minusSeconds(6 * 86_400), scanErrors = 0)),
                7_800_000_000, 8_000_000_000, 97.4,
            ),
            schedule = if (PluginFeature.SCHEDULE in off.value) null else Schedule(zone, plans.value.map { it.copy(next = next(it)) }),
        )
    }

    fun history(span: HistorySpan): History {
        val (step, count) = when (span) {
            HistorySpan.DAY -> 300L to 288
            HistorySpan.WEEK -> 1800L to 336
            HistorySpan.WEEKS -> 10_800L to 448
        }
        val end = now().epochSecond / step * step
        val start = Instant.ofEpochSecond(end - (count - 1) * step)
        fun series(base: Double, day: Double, noise: Double, seed: Int) = List(count) { index ->
            val seconds = start.epochSecond + index * step
            // Aus der Zeit gerechnet, damit dieselbe Stelle bei jedem Abruf gleich aussieht.
            val jitter = abs(sin(seconds / step * 12.9898 + seed) * 43758.5453) % 1.0
            base + day * sin((seconds % 86_400) / 86_400.0 * 2 * PI - 2) + noise * jitter * jitter
        }
        return History(
            start, step,
            mapOf(
                "cpu" to series(14.0, 6.0, 38.0, 1), "ram" to series(41.0, 3.0, 4.0, 2), "cpuTemp" to series(43.0, 4.0, 9.0, 3),
                "temp:disk1" to series(36.0, 2.0, 1.0, 4), "temp:disk2" to series(37.0, 2.0, 1.0, 5),
                "temp:disk3" to series(44.0, 3.0, 2.0, 6).mapIndexed { index, value -> value.takeUnless { index % 48 in 4..19 } },
                "use:array" to List(count) { 61.0 + it * 2.4 / count }, "use:cache" to series(41.0, 2.0, 3.0, 7),
                "gpuLoad:0" to series(12.0, 8.0, 40.0, 8),
            ),
        )
    }

    fun run(command: PluginCommand): PluginAnswer {
        when (command) {
            is PluginCommand.Switch -> off.update { if (command.on) it - command.feature else it + command.feature }
            is PluginCommand.SavePlan -> plans.update { all -> if (all.any { it.id == command.plan.id }) all.map { if (it.id == command.plan.id) command.plan else it } else all + command.plan }
            is PluginCommand.RemovePlan -> plans.update { all -> all.filterNot { it.id == command.id } }
            is PluginCommand.EnablePlan -> change(command.id) { it.copy(enabled = command.enabled, skipped = false) }
            is PluginCommand.SkipPlan -> change(command.id) { it.copy(skipped = command.skip) }
            else -> throw ApiFailure.Unsupported("demo")
        }
        return PluginAnswer()
    }

    private fun change(id: String, change: (Plan) -> Plan) = plans.update { all -> all.map { if (it.id == id) change(it) else it } }

    private fun next(plan: Plan): Instant? {
        if (!plan.enabled) return null
        val start = ZonedDateTime.ofInstant(now(), zone)
        val days = plan.date?.let(::listOf) ?: (0L..7).map(start.toLocalDate()::plusDays).filter { it.dayOfWeek in plan.days }
        return days.map { it.atTime(plan.time).atZone(zone) }.firstOrNull { it.isAfter(start) }?.toInstant()
    }
}
