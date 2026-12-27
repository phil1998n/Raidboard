// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId

/**
 * Das freiwillige Raidboard-Plugin auf dem Server. Seinen Stand liest die App über die API mit ihrem Schlüssel,
 * ändern lässt er sich nur mit der Anmeldung als root.
 */
sealed interface PluginInfo {
    data object Missing : PluginInfo

    /** Installiert, aber sein Stand ist nicht zu lesen, etwa kurz nach der Installation. */
    data object Unreadable : PluginInfo

    /** Neuer als diese App. */
    data object AppTooOld : PluginInfo
    data class Ready(val status: PluginStatus) : PluginInfo
}

/** Die Funktionen des Plugins. [key] ist ihr Name in der Schnittstelle. */
enum class PluginFeature(val key: String, val switchable: Boolean = false) {
    PUSH("push", true), HISTORY("history", true), SCHEDULE("schedule", true), DISCOVERY("discovery", true),
    SMART("smart"), UPDATES("updates"), GPU("gpu"), FANS("fans"), ZFS("zfs"),
}

data class PluginFeatureState(val state: State, val reason: String? = null) {
    enum class State { OK, OFF, BLOCKED, WAITING, UNAVAILABLE, ERROR }
}

data class PluginStatus(
    val version: String,
    val time: Instant,
    val intervalSeconds: Long,
    val features: Map<PluginFeature, PluginFeatureState>,
    val push: PluginPush? = null,
    val smart: List<PluginSmart> = emptyList(),
    val updates: PluginUpdates? = null,
    val fans: List<Fan> = emptyList(),
    val gpus: List<Gpu> = emptyList(),
    val zfs: Zfs? = null,
    val schedule: Schedule? = null,
) {
    fun isOk(feature: PluginFeature) = features[feature]?.state == PluginFeatureState.State.OK

    fun smartOf(disk: String): PluginSmart? = if (isOk(PluginFeature.SMART)) smart.firstOrNull { it.disk == disk } else null

    /** Zwei Läufe dürfen ausfallen. Danach gilt das Plugin als stehengeblieben, und nichts davon ist mehr aktuell. */
    fun isStale(now: Instant): Boolean = now.epochSecond - time.epochSecond > 3 * intervalSeconds
}

data class PluginPush(
    /** Öffentlicher Schlüssel des Servers, `null` bis zum ersten verbundenen Handy. */
    val key: String?,
    /** Ob Unraid Warnungen und Alarme überhaupt an Agenten weitergibt. `null`, wenn unbekannt. */
    val warnings: Boolean?,
    val alerts: Boolean?,
    val devices: List<PushDevice>,
)

data class PushDevice(val id: String, val active: Boolean, val last: LastPush?) {
    data class LastPush(val time: Instant, val outcome: String, val status: Int)
}

/** [readAt]: wann Unraid die Werte gelesen hat. Bei einer schlafenden Platte ist das länger her. */
data class PluginSmart(val disk: String, val asleep: Boolean, val readAt: Instant?, val report: SmartReport)

/** [checkedAt] ist `null`, solange Unraid seit dem Start nicht nach Updates gesucht hat. */
data class PluginUpdates(val checkedAt: Instant?, val plugins: List<InstalledPlugin>) {
    val available: List<InstalledPlugin> get() = plugins.filter { it.available != null }
}

data class InstalledPlugin(val name: String, val installed: String, val available: String?)

data class Fan(val name: String, val rpm: Int)

data class Gpu(
    val name: String,
    val asleep: Boolean = false,
    val load: Double? = null,
    val memoryUsed: Long? = null,
    val memoryTotal: Long? = null,
    val temperature: Double? = null,
    val fanPercent: Int? = null,
    val fanRpm: Int? = null,
    val watts: Double? = null,
)

data class Zfs(val pools: List<ZfsPool>, val cacheBytes: Long? = null, val cacheMaxBytes: Long? = null, val cacheHitPercent: Double? = null)

data class ZfsPool(
    val name: String,
    /** So nennt ihn ZFS, etwa `ONLINE` oder `DEGRADED`. */
    val state: String,
    val size: Long?,
    val used: Long?,
    val faultyDevices: Int = 0,
    val errors: Errors = Errors.NONE,
    /** Laufende Prüfung in Prozent. */
    val scanPercent: Double? = null,
    val lastScan: Instant? = null,
    val scanErrors: Long? = null,
) {
    enum class Errors { NONE, DEVICES, DATA }

    val healthy: Boolean get() = state == "ONLINE" && faultyDevices == 0 && errors == Errors.NONE
}

data class Schedule(val zone: ZoneId, val plans: List<Plan>)

data class Plan(
    /** 16 Hexziffern, von der App gewählt. */
    val id: String,
    val action: PlanAction,
    /** Name des Containers, bei Server-Aktionen leer. */
    val target: String,
    /** Nach der Uhr des Servers. */
    val time: LocalTime,
    /** Leer bei einem einmaligen Termin. */
    val days: Set<DayOfWeek> = emptySet(),
    val date: LocalDate? = null,
    val enabled: Boolean = true,
    val next: Instant? = null,
    val skipped: Boolean = false,
    val last: Outcome? = null,
) {
    /** Ein einmaliger Termin, dessen Zeit vorbei ist. Er lässt sich nur mit einem neuen Tag wieder einschalten. */
    fun isOver(zone: ZoneId, now: Instant): Boolean = date != null && !enabled && !date.atTime(time).atZone(zone).toInstant().isAfter(now)

    data class Outcome(val time: Instant, val result: Result, val reason: String?)
    enum class Result { DONE, SKIPPED, FAILED }

    companion object {
        /** So viele nimmt das Plugin an. */
        const val MAX = 20
    }
}

enum class PlanAction(val key: String) {
    START("container_start"), STOP("container_stop"), RESTART("container_restart"), REBOOT("reboot"), SHUT_DOWN("shutdown");

    val concernsServer: Boolean get() = this == REBOOT || this == SHUT_DOWN
}

/** Ab welcher Stufe der Server sofort meldet. */
enum class PushLevel(val key: String) { ALL("normal"), WARNINGS("warning"), ALERTS("alert") }

/** Was Google und das Plugin zum Zustellen brauchen. */
class PushSubscription(val endpoint: String, val publicKey: String, val auth: String)

/** Änderungen am Plugin, immer mit Anmeldung als root. */
sealed interface PluginCommand {
    /** Legt beim ersten Mal den Schlüssel des Servers an und nennt den öffentlichen Teil. */
    data object Key : PluginCommand

    /** [client] ist geheim und weist dieses Handy später als Besitzer des Eintrags aus. */
    class Register(val client: String, val name: String, val level: PushLevel, val subscription: PushSubscription) : PluginCommand
    class Test(val client: String) : PluginCommand
    class Unregister(val client: String) : PluginCommand
    data class Switch(val feature: PluginFeature, val on: Boolean) : PluginCommand
    data class SavePlan(val plan: Plan) : PluginCommand

    /** [next] ist der Termin, der dabei zu sehen war. Ist inzwischen ein anderer dran, lehnt das Plugin ab. */
    data class SkipPlan(val id: String, val skip: Boolean, val next: Instant?) : PluginCommand
    data class EnablePlan(val id: String, val enabled: Boolean) : PluginCommand
    data class RemovePlan(val id: String) : PluginCommand
}

/** [outcome] und [status] gehören zur Testmeldung: was der Zustelldienst geantwortet hat. */
data class PluginAnswer(val key: String? = null, val outcome: String? = null, val status: Int = 0)

enum class HistorySpan(val file: String) { DAY("raidboard-day.json"), WEEK("raidboard-week.json"), WEEKS("raidboard-weeks.json") }

/** Gemessene Reihen. Eine Lücke heißt: nicht gemessen, etwa weil die Platte schlief oder der Server aus war. */
data class History(val start: Instant, val stepSeconds: Long, val series: Map<String, List<Double?>>) {
    val length: Int get() = series.values.maxOfOrNull { it.size } ?: 0

    fun timeAt(index: Int): Instant = start.plusSeconds(index * stepSeconds)
}
