// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.state

import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.*
import java.time.Instant

/** Welche Aktionen gerade möglich sind und warum nicht. */
data class Access(
    val permissions: Section<Permissions> = Section(),
    val viewOnly: Boolean = false,
    val running: Set<String> = emptySet(),
    /** Ob das, worauf sich die Aktionen einer Seite stützen, vom Server bestätigt ist, siehe [on]. */
    private val basisConfirmed: Boolean = true,
) {
    enum class Hint { VIEW_ONLY, NO_PERMISSION, PERMISSIONS_UNKNOWN }

    fun canControl(area: Area): Boolean = !viewOnly && (area.needsRoot || permissions.data?.canUpdate?.contains(area) == true)
    /** Alte Werte dürfen zu sehen sein, aber nichts auslösen. Die Knöpfe bleiben dann stehen und sind nur gesperrt. */
    val isReady: Boolean get() = basisConfirmed && !permissions.outdated
    fun isEnabled(target: String): Boolean = isReady && !isRunning(target)

    /** Für Aktionen, die sich auf [section] beziehen. */
    fun on(section: Section<*>): Access = copy(basisConfirmed = section.isConfirmed)
    fun isRunning(target: String): Boolean = target in running
    /** Auch dann nicht, wenn eine andere laufende Aktion im Weg ist. */
    fun isEnabled(action: ServerAction): Boolean = isReady && !action.isBlockedBy(running)

    /** Erklärung, warum in diesem Bereich Schaltflächen fehlen. */
    fun hint(area: Area): Hint? = when {
        canControl(area) || permissions.isLoading || permissions.outdated -> null
        viewOnly -> Hint.VIEW_ONLY
        permissions.data == null -> Hint.PERMISSIONS_UNKNOWN
        else -> Hint.NO_PERMISSION
    }
}

data class OverviewUiState(
    val system: Section<SystemStatus> = Section(),
    val temperatures: Section<List<TemperatureReading>?> = Section(),
    val storage: Section<StorageStatus> = Section(),
    val containers: Section<List<Container>> = Section(),
    val vms: Section<List<VirtualMachine>> = Section(),
    val access: Access = Access(),
    /** Unraids API kann den Server nicht neu starten. Das geht nur mit eingerichtetem Verwaltungszugang. */
    val powerSupported: Boolean = false,
    val network: Section<List<NetworkInterface>> = Section(),
    /** Daten `null` heißt: keine USV. */
    val ups: Section<UpsStatus?> = Section(),
    val wake: WakeState = WakeState.UNAVAILABLE,
    /** Nur ein aktueller Stand, sonst `null`. */
    val plugin: PluginStatus? = null,
    val forecasts: List<Forecast> = emptyList(),
)

/** Ob sich ein ausgeschalteter Server vom Handy aus wecken lässt. */
enum class WakeState { UNAVAILABLE, READY, SENDING, WAITING, NO_HOME_NETWORK, NO_ANSWER }

/** Kurzfassung eines Servers, damit man auf der Übersicht zwischen allen blättern kann. */
data class ServerSummary(
    val serverId: String,
    val name: String,
    val active: Boolean,
    val system: Section<SystemStatus> = Section(),
    val storage: Section<StorageStatus> = Section(),
)

data class StorageUiState(
    val storage: Section<StorageStatus> = Section(),
    val shares: Section<List<Share>> = Section(),
    val access: Access = Access(),
    /** Ohne eingerichteten Verwaltungszugang führt jede Laufwerks-Aktion erst zur Anmeldung. */
    val rootReady: Boolean = false,
    /** Daten `null` heißt: Der Server verrät es nicht. */
    val moverRunning: Section<Boolean?> = Section(),
    val plugin: PluginStatus? = null,
    val forecasts: List<Forecast> = emptyList(),
) {
    /** Das Plugin hat die Werte auch ohne Anmeldung, und selbst dann, wenn die Platte schläft. */
    fun hasKeptSmart(disk: Disk) = plugin?.smartOf(disk.name) != null
}

data class DockerUiState(
    val containers: Section<List<Container>> = Section(),
    /** Fällt unabhängig von der Liste aus. Zugriff mit `stats.data?.get(container)`. */
    val stats: Section<ContainerStatsMap> = Section(),
    val access: Access = Access(),
    val updatesCheckedAt: Instant? = null,
    /** Namen der angehefteten Container. */
    val pinned: Set<String> = emptySet(),
)

data class ParityUiState(val history: Section<List<ParityRun>> = Section(), val current: ParityStatus? = null)

data class ContainerUiState(
    val container: Container?,
    val containers: Section<List<Container>>,
    val logs: Section<List<LogLine>>,
    val stats: Section<ContainerStatsMap>,
    val access: Access,
    val pinned: Set<String> = emptySet(),
)

data class VmsUiState(val vms: Section<List<VirtualMachine>> = Section(), val access: Access = Access())

data class NotificationsUiState(
    val unread: Section<List<ServerNotification>> = Section(),
    val archive: Section<List<ServerNotification>> = Section(),
    val access: Access = Access(),
)

/** Rückfrage vor einer Aktion. Beim Array-Stopp, Neustart und Herunterfahren mit dem, was dadurch endet. `null` heißt unbekannt. */
data class Confirmation(
    val action: ServerAction,
    /** Der Server, für den die Rückfrage gilt. Bei Wechsel verfällt sie. */
    val serverId: String,
    val serverName: String,
    val runningContainers: Int? = null,
    val runningVms: Int? = null,
    val parityActive: Boolean? = null,
    val checking: Boolean = false,
    /** Das Array hat verschlüsselte Platten und braucht zum Start vielleicht ein Passwort. */
    val encryptedDisks: Boolean = false,
    /** Das Passwort ginge offen durchs Netz. Wer trotzdem startet, stimmt genau dieser Adresse in diesem Netz zu. */
    val unencrypted: UnencryptedConsent? = null,
) {
    val unencryptedConnection: Boolean get() = unencrypted != null
}
