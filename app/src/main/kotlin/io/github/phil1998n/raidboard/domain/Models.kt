// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

@file:UseSerializers(InstantSerializer::class)

package io.github.phil1998n.raidboard.domain

import java.time.Instant
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

object InstantSerializer : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("Instant", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Instant) = encoder.encodeString(value.toString())
    override fun deserialize(decoder: Decoder): Instant = Instant.parse(decoder.decodeString())
}

data class ServerIdentity(val hostname: String?, val unraidVersion: String?, val apiVersion: String?)

@Serializable
data class SystemStatus(
    val hostname: String?,
    val unraidVersion: String?,
    val apiVersion: String?,
    val cpuModel: String?,
    val bootedAt: Instant?,
    /** `null` heißt unbekannt und darf nicht als 0 angezeigt werden. */
    val cpuPercent: Double?,
    val memoryPercent: Double?,
    val memoryTotalBytes: Long?,
    val memoryAvailableBytes: Long?,
)

@Serializable
data class TemperatureReading(val id: String, val name: String, val celsius: Double, val level: Level, val kind: Kind = Kind.OTHER) {
    enum class Kind { CPU, GPU, BOARD, DRIVE, OTHER }
    enum class Level { NORMAL, WARNING, CRITICAL, UNKNOWN }
}

enum class ArrayState { STARTED, STOPPED, PROBLEM }

@Serializable
data class StorageStatus(
    val state: ArrayState,
    /** Rohwert der API, etwa `DISABLE_DISK`, für die Anzeige bei [ArrayState.PROBLEM]. */
    val rawState: String,
    val totalBytes: Long?,
    val usedBytes: Long?,
    val freeBytes: Long?,
    val parities: List<Disk>,
    val disks: List<Disk>,
    val pools: List<Disk>,
    val parity: ParityStatus,
) {
    val allDisks: List<Disk> get() = parities + disks + pools
}

enum class DiskHealth { OK, WARNING, ERROR, EMPTY, UNKNOWN }

@Serializable
data class Disk(
    val id: String,
    val name: String,
    val device: String?,
    val sizeBytes: Long?,
    val usedBytes: Long?,
    val freeBytes: Long?,
    val fileSystem: String?,
    val temperatureCelsius: Int?,
    /** `null`, wenn der Server den Zustand nicht meldet. */
    val spinning: Boolean?,
    val errors: Long?,
    val health: DiskHealth,
    val rotational: Boolean?,
    val comment: String?,
    /** In Unraid eingestellte Grenzwerte. `null`, wenn der Server sie für diese Platte nicht liefert. */
    val warnTemperatureCelsius: Int? = null,
    val criticalTemperatureCelsius: Int? = null,
) {
    /** Unraid nennt verschlüsselte Platten etwa `luks:xfs`, auch bei gestopptem Array. */
    val isEncrypted: Boolean get() = fileSystem?.startsWith("luks:", ignoreCase = true) == true
}

@Serializable
data class ParityStatus(
    val phase: Phase,
    val progressPercent: Int?,
    val speedMbPerSecond: String?,
    val errors: Int?,
    val correcting: Boolean?,
    val lastRun: Instant?,
) {
    enum class Phase { NEVER_RUN, RUNNING, PAUSED, COMPLETED, CANCELLED, FAILED, UNKNOWN }

    val isActive: Boolean get() = phase == Phase.RUNNING || phase == Phase.PAUSED
}

/** Eine beendete Prüfung aus Unraids Verlauf. */
data class ParityRun(
    val date: Instant?,
    val seconds: Long?,
    val bytesPerSecond: Long?,
    val phase: ParityStatus.Phase,
    val errors: Int?,
)

@Serializable
data class NetworkInterface(
    val name: String,
    val address: String?,
    val up: Boolean?,
    val megabitsPerSecond: Int?,
    val receivedBytes: Long,
    val sentBytes: Long,
    /** Uhr des Servers. */
    val measuredAt: Instant?,
    /** Selbst aus zwei Ständen berechnet. `null`, bis es zwei gibt. */
    val receivingPerSecond: Long? = null,
    val sendingPerSecond: Long? = null,
    /** Hardware-Adresse, damit sich der Server später wecken lässt. */
    val mac: String? = null,
)

@Serializable
data class UpsStatus(
    val name: String,
    val state: State,
    /** Rohwert, etwa `ONLINE` oder `ONBATT LOWBATT`. */
    val rawState: String,
    val chargePercent: Int?,
    val runtimeSeconds: Int?,
    val loadPercent: Int?,
    val watts: Int?,
) {
    enum class State { ONLINE, ON_BATTERY, LOW_BATTERY, REPLACE_BATTERY, DISCONNECTED, UNKNOWN }
}

@Serializable
data class Share(
    val id: String,
    val name: String,
    val comment: String?,
    val usedBytes: Long?,
    val freeBytes: Long?,
    val usesCache: Boolean?,
)

/** SMART-Werte eines Laufwerks, wie Unraid sie zeigt. Leer, wenn es schläft oder keine liefert. */
data class SmartReport(
    /** Urteil des Laufwerks über sich selbst, `null` ohne Angabe. */
    val passed: Boolean?,
    val model: String?,
    val serial: String?,
    val firmware: String?,
    val attributes: List<SmartAttribute>,
    /** Gesetzt, wenn das Raidboard-Plugin die Werte aufgehoben hat, statt sie jetzt zu lesen. */
    val readAt: java.time.Instant? = null,
) {
    val isEmpty: Boolean get() = passed == null && model == null && attributes.isEmpty()
}

data class SmartAttribute(
    /** Nummer bei SATA-Laufwerken. NVMe und SAS kennen nur Namen. */
    val id: Int?,
    val name: String,
    val raw: String,
    val value: Int? = null,
    val worst: Int? = null,
    val threshold: Int? = null,
    val level: Level = Level.NORMAL,
) {
    /** So hebt auch Unraid die Zeile hervor. */
    enum class Level { NORMAL, WARNING, CRITICAL }
}

enum class ContainerState { RUNNING, PAUSED, STOPPED, UNKNOWN }

@Serializable
data class Container(
    val id: String,
    val name: String,
    val image: String,
    val state: ContainerState,
    val statusText: String,
    val autoStart: Boolean,
    val iconUrl: String?,
    val webUiUrl: String?,
    val updateAvailable: Boolean?,
    val ports: List<String>,
)

/** Platz auf der Platte. `null` heißt: Der Server nennt den Wert nicht. */
data class ContainerSize(
    /** Alles, was der Container sieht, also samt Image. Das teilen sich Container mit demselben Image. */
    val totalBytes: Long?,
    /** Seit dem Anlegen geschrieben, außerhalb von Freigaben. */
    val ownBytes: Long?,
    val logBytes: Long?,
) {
    /** Ein so großes Log füllt auf Dauer das Docker-Image. */
    val isLogLarge: Boolean get() = (logBytes ?: 0) >= 500_000_000

    companion object {
        val NONE = ContainerSize(null, null, null)
    }
}

/** Live-Auslastung. [cpuPercent] kann bei mehreren Kernen über 100 liegen. */
data class ContainerStats(val cpuPercent: Double, val memoryBytes: Long?, val memoryPercent: Double)

/** Neueste Werte je Container. Gestoppte Container haben keine, auch wenn noch alte gespeichert sind. */
data class ContainerStatsMap(private val byShortId: Map<String, ContainerStats> = emptyMap()) {
    operator fun get(container: Container): ContainerStats? =
        if (container.state == ContainerState.RUNNING) byShortId[shortId(container.id)] else null

    operator fun plus(update: Pair<String, ContainerStats>) = ContainerStatsMap(byShortId + (shortId(update.first) to update.second))

    private companion object {
        /** Die API nennt Container mal mit Server-Präfix, mal kurz mit 12 Zeichen. */
        fun shortId(id: String) = id.substringAfterLast(':').take(12)
    }
}

data class LogLine(val timestamp: String, val message: String)

enum class VmState { RUNNING, PAUSED, STOPPED, CRASHED, UNKNOWN }

@Serializable
data class VirtualMachine(val id: String, val name: String, val state: VmState)

enum class Importance { ALERT, WARNING, INFO }

data class NotificationCounts(val alerts: Int, val warnings: Int, val infos: Int) {
    val total: Int get() = alerts + warnings + infos
}

data class ServerNotification(
    val id: String,
    val title: String,
    val subject: String,
    val description: String,
    val importance: Importance,
    val timestamp: Instant?,
    val archived: Boolean,
)
