// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

import kotlinx.serialization.Serializable

enum class Area {
    ARRAY, DOCKER, VMS, NOTIFICATIONS,

    /** Neustart und Herunterfahren. Läuft über die Anmeldung als root, der API-Schlüssel sagt darüber nichts aus. */
    POWER,

    /** Mover und Plattenschlaf, ebenfalls nur mit der Anmeldung als root. */
    DRIVES;

    val needsRoot: Boolean get() = this == POWER || this == DRIVES
}

/** Was der API-Schlüssel darf. Unbekanntes gilt als nicht erlaubt. */
@Serializable
data class Permissions(val canUpdate: Set<Area>) {
    fun allows(action: ServerAction): Boolean = action.area.needsRoot || action.area in canUpdate

    companion object {
        val NONE = Permissions(emptySet())
        val ALL = Permissions(Area.entries.toSet())
    }
}

/**
 * Ausdrückliches Ja zum offenen Versand an [address]. Es endet mit dem nächsten Netzwechsel, denn danach kann unter
 * derselben Adresse ein anderes Gerät stehen.
 */
data class UnencryptedConsent(val address: ServerAddress, val networkGeneration: Int)

/** Jede Änderung am Server läuft über eine dieser Aktionen, damit Rechte an einer Stelle geprüft werden. */
sealed interface ServerAction {
    val area: Area

    /** Gleiche Ziele laufen nie doppelt, auch nicht bei schnellem Doppeltippen. */
    val target: String

    /** Aktionen, die Dienste unterbrechen oder Daten gefährden können, brauchen eine Rückfrage. */
    val needsConfirmation: Boolean

    /**
     * Ob eine der laufenden Aktionen dieser in die Quere käme. „Alle aktualisieren“ hält Container an und legt sie neu an,
     * daneben darf niemand einzelne anfassen, und umgekehrt.
     */
    fun isBlockedBy(running: Set<String>): Boolean = target in running

    sealed interface ArrayAction : ServerAction {
        override val area get() = Area.ARRAY
        override val target get() = "array"
    }

    /** [password] entsperrt verschlüsselte Platten. Es bleibt nur im Speicher und erscheint in keinem Text. */
    class StartArray(val password: String? = null, val allowUnencrypted: UnencryptedConsent? = null) : ArrayAction {
        override val needsConfirmation = true
        override fun toString() = "StartArray"
    }
    data object StopArray : ArrayAction { override val needsConfirmation = true }
    data class StartParityCheck(val correct: Boolean) : ArrayAction { override val needsConfirmation = true }
    data object PauseParityCheck : ArrayAction { override val needsConfirmation = false }
    data object ResumeParityCheck : ArrayAction { override val needsConfirmation = false }
    data object CancelParityCheck : ArrayAction { override val needsConfirmation = true }

    /** Betrifft den ganzen Server. Danach ist er für die App erst einmal nicht erreichbar. */
    sealed interface PowerAction : ServerAction {
        override val area get() = Area.POWER
        override val target get() = "power"
        override val needsConfirmation get() = true
    }

    data object RestartServer : PowerAction
    data object ShutDownServer : PowerAction

    /** Verschiebt sofort zwischen Pools und Array, was sonst zur eingestellten Zeit dran wäre. */
    data object StartMover : ServerAction {
        override val area = Area.DRIVES
        override val target = "mover"
        override val needsConfirmation = true
    }

    /** Legt eine Platte schlafen oder weckt sie. [name] ist Unraids Name wie `disk1`. */
    data class SpinDisk(val name: String, val up: Boolean) : ServerAction {
        override val area get() = Area.DRIVES
        override val target get() = "disk:$name"
        override val needsConfirmation get() = false
    }

    data class SpinAllDisks(val up: Boolean) : ServerAction {
        override val area get() = Area.DRIVES
        override val target get() = "disks"
        override val needsConfirmation get() = false
    }

    data class ContainerAction(val id: String, val name: String, val kind: Kind) : ServerAction {
        enum class Kind { START, STOP, RESTART, PAUSE, RESUME, UPDATE }

        override val area get() = Area.DOCKER
        override val target get() = CONTAINER + id
        override val needsConfirmation get() = kind == Kind.STOP || kind == Kind.RESTART || kind == Kind.UPDATE
        override fun isBlockedBy(running: Set<String>) = target in running || UpdateAllContainers.target in running
    }

    /** Dieselbe Aktion für mehrere Container, nacheinander. */
    data class ContainerBatch(val kind: ContainerAction.Kind, val containers: List<ContainerAction>) : ServerAction {
        override val area get() = Area.DOCKER
        override val target get() = CONTAINER_BATCH
        override val needsConfirmation get() = containers.any { it.needsConfirmation }
        override fun isBlockedBy(running: Set<String>) = target in running || UpdateAllContainers.target in running

        companion object {
            /** Nimmt nur, wofür die Aktion gerade Sinn ergibt. */
            fun of(kind: ContainerAction.Kind, chosen: List<Container>) = ContainerBatch(
                kind,
                chosen.filter { container ->
                    when (kind) {
                        ContainerAction.Kind.START -> container.state == ContainerState.STOPPED
                        ContainerAction.Kind.STOP -> container.state == ContainerState.RUNNING || container.state == ContainerState.PAUSED
                        ContainerAction.Kind.RESTART, ContainerAction.Kind.PAUSE -> container.state == ContainerState.RUNNING
                        ContainerAction.Kind.RESUME -> container.state == ContainerState.PAUSED
                        ContainerAction.Kind.UPDATE -> container.updateAvailable == true
                    }
                }.map { ContainerAction(it.id, it.name, kind) },
            )
        }
    }

    /** Lässt den Server bei den Registries nachsehen. Ändert an den Containern selbst nichts. */
    data object CheckForUpdates : ServerAction {
        override val area = Area.DOCKER
        override val target = "container-updates"
        override val needsConfirmation = false
    }

    data object UpdateAllContainers : ServerAction {
        override val area = Area.DOCKER
        override val target = "containers"
        override val needsConfirmation = true
        override fun isBlockedBy(running: Set<String>) = running.any { it == target || it == CONTAINER_BATCH || it.startsWith(CONTAINER) }
    }

    data class VmAction(val id: String, val name: String, val kind: Kind) : ServerAction {
        enum class Kind { START, STOP, PAUSE, RESUME, REBOOT, FORCE_STOP }

        override val area get() = Area.VMS
        override val target get() = "vm:$id"
        override val needsConfirmation get() = kind == Kind.STOP || kind == Kind.REBOOT || kind == Kind.FORCE_STOP
    }

    data class ArchiveNotification(val id: String) : ServerAction {
        override val area get() = Area.NOTIFICATIONS
        override val target get() = "notification:$id"
        override val needsConfirmation get() = false
    }

    data object ArchiveAllNotifications : ServerAction {
        override val area = Area.NOTIFICATIONS
        override val target = "notifications"
        override val needsConfirmation = true
    }
}

private const val CONTAINER = "container:"
private const val CONTAINER_BATCH = "container-batch"
