// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.widget

import io.github.phil1998n.raidboard.background.JsonFile
import io.github.phil1998n.raidboard.background.newSalt
import io.github.phil1998n.raidboard.domain.ArrayState
import io.github.phil1998n.raidboard.domain.DiskHealth
import io.github.phil1998n.raidboard.domain.StorageStatus
import io.github.phil1998n.raidboard.domain.TemperatureReading
import io.github.phil1998n.raidboard.ui.components.Heat
import io.github.phil1998n.raidboard.ui.components.heat
import io.github.phil1998n.raidboard.ui.screens.overview.summarize
import java.io.File
import kotlin.math.roundToInt
import kotlinx.serialization.Serializable

@Serializable
data class WidgetSettings(
    /** `null` heißt: der Server, der in der App gewählt ist. */
    val server: String? = null,
    /** Zeigt Werte, obwohl die App-Sperre an ist. Verfällt, sobald jemand die Sperre neu einschaltet. */
    val showWhenLocked: Boolean = false,
    /** Erlaubt Abfragen über http im Hintergrund, und auch dann nur im bekannten Netz. */
    val httpInBackground: Boolean = false,
)

@Serializable
data class WidgetTemperature(val kind: TemperatureReading.Kind, val name: String, val celsius: Int, val level: TemperatureReading.Level)

/** Was mit einer Platte nicht stimmt, das Schlimmste zuerst. */
enum class DiskTrouble(val severe: Boolean) { ERROR(true), HOT(true), READ_ERRORS(true), WARM(false), WARNING(false) }

@Serializable
data class WidgetDisk(val name: String, val celsius: Int?, val sleeping: Boolean, val heat: Heat?, val trouble: DiskTrouble?)

/** Die letzten Werte eines Servers. Nur, was das Widget zeigt, also keine Seriennummern, Modelle oder Freigaben. */
@Serializable
data class WidgetSnapshot(
    val at: Long,
    val state: ArrayState,
    val rawState: String,
    val freeBytes: Long?,
    val parityPercent: Int?,
    val temperatures: List<WidgetTemperature>,
    val disks: List<WidgetDisk>,
)

enum class WidgetProblem { OFFLINE, CHECK_APP }

@Serializable
data class WidgetServer(
    val snapshot: WidgetSnapshot? = null,
    val problem: WidgetProblem? = null,
    /** Netz, in dem der Server zuletzt auf ausdrücklichen Wunsch geantwortet hat, als gesalzener Hash. */
    val network: String? = null,
)

@Serializable
data class WidgetData(
    val salt: String = "",
    /** Stand der App-Sperre, zu dem die Freigaben in [widgets] gehören. */
    val locked: Boolean = false,
    val widgets: Map<Int, WidgetSettings> = emptyMap(),
    val servers: Map<String, WidgetServer> = emptyMap(),
)

internal fun snapshotOf(storage: StorageStatus, temperatures: List<TemperatureReading>, now: Long) = WidgetSnapshot(
    at = now,
    state = storage.state,
    rawState = storage.rawState,
    freeBytes = storage.freeBytes,
    parityPercent = storage.parity.progressPercent.takeIf { storage.parity.isActive },
    temperatures = summarize(temperatures).map { WidgetTemperature(it.kind, it.name, it.celsius.roundToInt(), it.level) },
    disks = (storage.disks + storage.parities + storage.pools).map { disk ->
        WidgetDisk(
            disk.name, disk.temperatureCelsius, disk.spinning == false, disk.heat,
            when {
                disk.health == DiskHealth.ERROR -> DiskTrouble.ERROR
                disk.heat == Heat.HOT -> DiskTrouble.HOT
                (disk.errors ?: 0) > 0 -> DiskTrouble.READ_ERRORS
                disk.heat == Heat.WARM -> DiskTrouble.WARM
                disk.health == DiskHealth.WARNING -> DiskTrouble.WARNING
                else -> null
            },
        )
    },
)

/** Einstellungen und letzte Werte aller Widgets. Enthält weder Adressen noch Schlüssel. */
class WidgetStore(file: File) {
    // Fehlt die Datei oder ist sie beschädigt, beginnt das Widget von vorn. Verloren geht dabei nur die Auswahl.
    private val file = JsonFile(file, WidgetData.serializer()) { stored ->
        (stored ?: WidgetData()).let { it.copy(salt = it.salt.ifEmpty { newSalt() }) }
    }

    suspend fun read(): WidgetData = file.read()

    suspend fun update(change: (WidgetData) -> WidgetData): WidgetData = file.update(change)
}
