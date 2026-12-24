// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.plugin

import io.github.phil1998n.raidboard.domain.*
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.util.Locale
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Name, unter dem Unraid das Plugin führt. */
const val RAIDBOARD_PLUGIN = "raidboard.plg"
const val PLUGIN_STATUS_FILE = "raidboard.json"

/** Dieses Format versteht die App. Neue Felder ändern die Nummer nicht. */
private const val SCHEMA = 1
private const val MAX_TEXT = 200
private const val MAX_ITEMS = 300
/** Acht Wochen zu je drei Stunden sind 448 Werte, ein Tag hat 288. */
private const val MAX_VALUES = 1000
private val PLAN_ID = Regex("[0-9a-f]{16}")

/**
 * Liest den Stand des Plugins. Jeder Teil steht für sich: Was fehlt oder anders aussieht als erwartet, bleibt leer
 * und reißt den Rest nicht mit.
 */
internal fun parsePluginStatus(line: String?): PluginInfo {
    val root = line?.toJson() ?: return PluginInfo.Unreadable
    val schema = root.whole("schema") ?: return PluginInfo.Unreadable
    if (schema > SCHEMA) return PluginInfo.AppTooOld
    val features = root.child("features")
    return PluginInfo.Ready(
        PluginStatus(
            version = root.text("version").orEmpty(),
            time = root.instant("time") ?: return PluginInfo.Unreadable,
            intervalSeconds = root.whole("interval")?.takeIf { it in 1..86_400 } ?: 300,
            features = PluginFeature.entries.mapNotNull { feature ->
                val entry = features?.child(feature.key) ?: return@mapNotNull null
                val state = PluginFeatureState.State.entries.firstOrNull { it.name.equals(entry.text("state"), ignoreCase = true) } ?: return@mapNotNull null
                feature to PluginFeatureState(state, entry.text("reason"))
            }.toMap(),
            push = root.child("push")?.let(::push),
            smart = root.children("smart").mapNotNull(::smart),
            updates = root.child("updates")?.let { updates ->
                PluginUpdates(
                    updates.instant("checked"),
                    updates.children("plugins").mapNotNull { InstalledPlugin(it.text("name") ?: return@mapNotNull null, it.text("installed").orEmpty(), it.text("available")) },
                )
            },
            fans = root.children("fans").mapNotNull { Fan(it.text("name") ?: return@mapNotNull null, it.whole("rpm")?.toInt() ?: return@mapNotNull null) },
            gpus = root.children("gpu").mapNotNull(::gpu),
            zfs = root.child("zfs")?.let(::zfs),
            schedule = root.child("schedule")?.let(::schedule),
        ),
    )
}

internal fun parseHistory(line: String?): History? {
    val root = line?.toJson()?.takeIf { it.whole("schema") == SCHEMA.toLong() } ?: return null
    val step = root.whole("step")?.takeIf { it in 60..86_400 } ?: return null
    val series = root.child("series").orEmpty().entries.take(MAX_ITEMS).associate { (name, values) ->
        name.take(MAX_TEXT) to (values as? JsonArray).orEmpty().take(MAX_VALUES).map { it.number() }
    }.filterValues { values -> values.any { it != null } }
    return History(root.instant("start") ?: return null, step, series)
}

/** Antwort auf eine Änderung. Alles, was nicht wie das Plugin aussieht, gilt als Fehler. */
internal fun parsePluginAnswer(body: String): PluginAnswer {
    val answer = body.toJson() ?: throw ApiFailure.NotApplied()
    if ((answer["ok"] as? JsonPrimitive)?.content != "true") throw ApiFailure.PluginRefused(answer.text("error") ?: "internal")
    return PluginAnswer(answer.text("key"), answer.text("outcome"), answer.whole("status")?.toInt() ?: 0)
}

private fun push(push: JsonObject): PluginPush {
    val levels = push.child("levels")
    return PluginPush(
        push.text("key"), levels?.flag("warning"), levels?.flag("alert"),
        push.children("devices").mapNotNull { device ->
            val last = device.child("last")?.let { last ->
                last.instant("time")?.let { PushDevice.LastPush(it, last.text("outcome").orEmpty(), last.whole("status")?.toInt() ?: 0) }
            }
            PushDevice(device.text("id") ?: return@mapNotNull null, device.text("state") == "active", last)
        },
    )
}

/** Auf diese Werte achtet Unraid ab Werk: ersetzte, wartende und nicht lesbare Sektoren und Zeitüberschreitungen. */
private val WATCHED = setOf(5, 187, 188, 197, 198)

private fun smart(entry: JsonObject): PluginSmart? {
    val readAt = entry.instant("time")
    val attributes = entry.children("attributes").mapNotNull { attribute ->
        val id = attribute.whole("id")?.toInt()
        val raw = attribute.text("raw").orEmpty()
        val failed = attribute.text("failed")
        SmartAttribute(
            id, attribute.text("name")?.replace('_', ' ') ?: return@mapNotNull null, raw,
            attribute.whole("value")?.toInt(), attribute.whole("worst")?.toInt(), attribute.whole("threshold")?.toInt(),
            when {
                failed == "now" -> SmartAttribute.Level.CRITICAL
                failed == "past" || id in WATCHED && raw.trimStart().takeWhile(Char::isDigit).any { it != '0' } -> SmartAttribute.Level.WARNING
                else -> SmartAttribute.Level.NORMAL
            },
        )
    } + entry.child("nvme")?.let(::nvme).orEmpty()
    val passed = when (entry.text("health")) {
        "ok" -> true
        "failed" -> false
        else -> null
    }
    if (attributes.isEmpty() && passed == null) return null
    return PluginSmart(entry.text("name") ?: return null, entry.flag("asleep") == true, readAt, SmartReport(passed, null, null, null, attributes, readAt))
}

/** Mit denselben Namen, die Unraid auf seiner Seite zeigt. */
private fun nvme(values: JsonObject): List<SmartAttribute> {
    fun units(count: Long) = String.format(Locale.ROOT, "%.1f TB", count * 512_000.0 / 1e12)
    fun row(key: String, name: String, level: (Long) -> SmartAttribute.Level = { SmartAttribute.Level.NORMAL }, text: (Long) -> String = Long::toString) =
        values.whole(key)?.let { SmartAttribute(null, name, text(it), level = level(it)) }
    fun above(limit: Long): (Long) -> SmartAttribute.Level = { if (it > limit) SmartAttribute.Level.WARNING else SmartAttribute.Level.NORMAL }
    val spareLimit = values.whole("availableSpareThreshold") ?: 0
    return listOfNotNull(
        row("criticalWarning", "Critical warning", { if (it != 0L) SmartAttribute.Level.CRITICAL else SmartAttribute.Level.NORMAL }),
        row("availableSpare", "Available spare", { if (it < spareLimit) SmartAttribute.Level.CRITICAL else SmartAttribute.Level.NORMAL }) { "$it%" },
        row("availableSpareThreshold", "Available spare threshold") { "$it%" },
        row("percentageUsed", "Percentage used", above(99)) { "$it%" },
        row("dataUnitsRead", "Data units read", text = ::units),
        row("dataUnitsWritten", "Data units written", text = ::units),
        row("powerCycles", "Power cycles"),
        row("powerOnHours", "Power on hours"),
        row("unsafeShutdowns", "Unsafe shutdowns"),
        row("mediaErrors", "Media and data integrity errors", above(0)),
    )
}

private fun gpu(entry: JsonObject) = Gpu(
    entry.text("name") ?: "GPU", entry.flag("asleep") == true, entry.decimal("load"), entry.whole("memoryUsed"), entry.whole("memoryTotal"),
    entry.decimal("temperature"), entry.decimal("fanPercent")?.toInt(), entry.decimal("fanRpm")?.toInt(), entry.decimal("power"),
)

private fun zfs(entry: JsonObject): Zfs {
    val cache = entry.child("cache")
    return Zfs(
        entry.children("pools").mapNotNull { pool ->
            val scan = pool.child("scan")
            val running = scan?.text("state") in setOf("running", "paused")
            ZfsPool(
                pool.text("name") ?: return@mapNotNull null, pool.text("state")?.uppercase(Locale.ROOT).orEmpty(), pool.whole("size"), pool.whole("used"),
                pool.whole("faulty")?.toInt() ?: 0,
                when (pool.text("errors")) {
                    "devices" -> ZfsPool.Errors.DEVICES
                    "data" -> ZfsPool.Errors.DATA
                    else -> ZfsPool.Errors.NONE
                },
                scanPercent = if (running) scan?.decimal("percent") ?: 0.0 else null,
                lastScan = scan?.instant("time")?.takeIf { scan.text("state") == "done" }, scanErrors = scan?.whole("errors"),
            )
        },
        cache?.whole("size"), cache?.whole("max"), cache?.decimal("hitPercent"),
    )
}

private fun schedule(entry: JsonObject): Schedule? {
    val zone = runCatching { ZoneId.of(entry.text("zone")) }.getOrNull() ?: return null
    return Schedule(
        zone,
        entry.children("plans").mapNotNull { plan ->
            runCatching {
                val last = plan.child("last")
                Plan(
                    id = plan.text("id")?.takeIf(PLAN_ID::matches) ?: return@mapNotNull null,
                    action = PlanAction.entries.first { it.key == plan.text("action") },
                    target = plan.text("target").orEmpty(),
                    time = LocalTime.parse(plan.text("time")),
                    days = (plan["days"] as? JsonArray).orEmpty().mapNotNull { it.number()?.toInt() }.filter { it in 1..7 }.map(DayOfWeek::of).toSet(),
                    date = plan.text("date")?.let(LocalDate::parse),
                    enabled = plan.flag("enabled") == true,
                    next = plan.instant("next"),
                    skipped = plan.flag("skipped") == true,
                    last = last?.instant("time")?.let { time ->
                        Plan.Result.entries.firstOrNull { it.name.equals(last.text("outcome"), ignoreCase = true) }?.let { Plan.Outcome(time, it, last.text("reason")) }
                    },
                )
            }.getOrNull()
        }.distinctBy { it.id },
    )
}

private fun String.toJson(): JsonObject? = runCatching { Json.parseToJsonElement(this) as? JsonObject }.getOrNull()

private fun JsonObject.child(name: String) = this[name] as? JsonObject

private fun JsonObject.children(name: String) = (this[name] as? JsonArray).orEmpty().take(MAX_ITEMS).filterIsInstance<JsonObject>()

private fun JsonObject.value(name: String) = (this[name] as? JsonPrimitive)?.takeIf { it !is JsonNull }

private fun JsonObject.text(name: String) = value(name)?.content?.take(MAX_TEXT)?.ifEmpty { null }

private fun JsonObject.decimal(name: String) = this[name].number()

/** SMART-Werte stehen darin auch hexadezimal, etwa `0x04`. */
private fun JsonObject.whole(name: String): Long? = value(name)?.content?.let {
    if (it.startsWith("0x")) it.drop(2).toLongOrNull(16) else it.toLongOrNull() ?: it.toDoubleOrNull()?.takeIf(Double::isFinite)?.toLong()
}

private fun JsonObject.flag(name: String) = value(name)?.content?.toBooleanStrictOrNull()

private fun JsonObject.instant(name: String) = whole(name)?.takeIf { it in 1..32_503_680_000 }?.let(Instant::ofEpochSecond)

private fun JsonElement?.number() = (this as? JsonPrimitive)?.content?.toDoubleOrNull()?.takeIf(Double::isFinite)
