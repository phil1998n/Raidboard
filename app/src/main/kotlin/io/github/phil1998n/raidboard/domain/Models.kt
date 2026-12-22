package io.github.phil1998n.raidboard.domain

import java.time.Instant

data class ServerIdentity(val hostname: String?, val unraidVersion: String?, val apiVersion: String?)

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

data class TemperatureReading(val id: String, val name: String, val celsius: Double, val level: Level) {
    enum class Level { NORMAL, WARNING, CRITICAL, UNKNOWN }
}

enum class ArrayState { STARTED, STOPPED, PROBLEM }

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
)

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

data class Share(
    val id: String,
    val name: String,
    val comment: String?,
    val usedBytes: Long?,
    val freeBytes: Long?,
    val usesCache: Boolean?,
)

enum class ContainerState { RUNNING, PAUSED, STOPPED, UNKNOWN }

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

data class LogLine(val timestamp: String, val message: String)

enum class VmState { RUNNING, PAUSED, STOPPED, CRASHED, UNKNOWN }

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
