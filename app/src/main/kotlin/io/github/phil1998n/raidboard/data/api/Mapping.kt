// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.api

import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.domain.ArrayState
import io.github.phil1998n.raidboard.domain.ContainerState
import io.github.phil1998n.raidboard.domain.VmState
import io.github.phil1998n.raidboard.domain.NotificationCounts
import io.github.phil1998n.raidboard.domain.Share
import io.github.phil1998n.raidboard.domain.TemperatureReading
import io.github.phil1998n.raidboard.graphql.*
import io.github.phil1998n.raidboard.graphql.fragment.DiskFields
import io.github.phil1998n.raidboard.graphql.fragment.NotificationFields
import io.github.phil1998n.raidboard.graphql.type.ArrayDiskFsColor
import io.github.phil1998n.raidboard.graphql.type.ArrayDiskStatus
import io.github.phil1998n.raidboard.graphql.type.AuthAction
import io.github.phil1998n.raidboard.graphql.type.NotificationImportance
import io.github.phil1998n.raidboard.graphql.type.NotificationType
import io.github.phil1998n.raidboard.graphql.type.ParityCheckStatus
import io.github.phil1998n.raidboard.graphql.type.Resource
import io.github.phil1998n.raidboard.graphql.type.Role
import io.github.phil1998n.raidboard.graphql.type.SensorType
import io.github.phil1998n.raidboard.graphql.type.TemperatureStatus
import io.github.phil1998n.raidboard.graphql.type.TemperatureUnit
import java.time.Instant
import java.time.OffsetDateTime
import io.github.phil1998n.raidboard.graphql.type.ArrayState as ApiArrayState
import io.github.phil1998n.raidboard.graphql.type.ContainerState as ApiContainerState
import io.github.phil1998n.raidboard.graphql.type.VmState as ApiVmState

internal fun parseInstant(text: String?): Instant? =
    text?.let { runCatching { OffsetDateTime.parse(it).toInstant() }.getOrNull() }

private fun Long.kibToBytes(): Long = this * 1024
private fun String.kibToBytes(): Long? = toDoubleOrNull()?.let { (it * 1024).toLong() }

internal fun MeQuery.Data.toDomain(): Permissions {
    if (Role.ADMIN in me.roles) return Permissions.ALL
    val areas = me.permissions.orEmpty()
        .filter { AuthAction.UPDATE_ANY in it.actions }
        .mapNotNull {
            when (it.resource) {
                Resource.ARRAY -> Area.ARRAY
                Resource.DOCKER -> Area.DOCKER
                Resource.VMS -> Area.VMS
                Resource.NOTIFICATIONS -> Area.NOTIFICATIONS
                else -> null
            }
        }
    return Permissions(areas.toSet())
}

internal fun SystemQuery.Data.toDomain() = SystemStatus(
    hostname = info.os.hostname,
    unraidVersion = info.versions.core.unraid,
    apiVersion = info.versions.core.api,
    cpuModel = info.cpu.brand,
    bootedAt = parseInstant(info.os.uptime),
    cpuPercent = metrics.cpu?.percentTotal,
    memoryPercent = metrics.memory?.percentTotal,
    memoryTotalBytes = metrics.memory?.total,
    memoryAvailableBytes = metrics.memory?.available,
)

internal fun TemperaturesQuery.Data.toDomain(): List<TemperatureReading> =
    metrics.temperature?.sensors.orEmpty().mapNotNull { sensor ->
        val value = sensor.current.value
        val celsius = when (sensor.current.unit) {
            TemperatureUnit.CELSIUS -> value
            TemperatureUnit.FAHRENHEIT -> (value - 32) / 1.8
            TemperatureUnit.KELVIN -> value - 273.15
            TemperatureUnit.RANKINE -> value / 1.8 - 273.15
            else -> return@mapNotNull null
        }
        val kind = sensorKind(sensor.id, sensor.name, sensor.type)
        // Nicht angeschlossene Fühler melden 0 oder den Anschlag.
        if (kind == null || celsius <= 0 || celsius >= 120) return@mapNotNull null
        val level = when (sensor.current.status) {
            TemperatureStatus.NORMAL -> TemperatureReading.Level.NORMAL
            TemperatureStatus.WARNING -> TemperatureReading.Level.WARNING
            TemperatureStatus.CRITICAL -> TemperatureReading.Level.CRITICAL
            else -> TemperatureReading.Level.UNKNOWN
        }
        TemperatureReading(sensor.id, sensor.name, celsius, level, kind)
    }

/**
 * Unraid meldet jeden Wert von lm-sensors als Temperatur, auch Spannungen, Lüfter und Leistung.
 * Die Kennung lautet dort `chip:beschriftung:temp1_input`, und nur `temp` misst Grad. `null` heißt: keine Temperatur.
 */
internal fun sensorKind(id: String, name: String, type: SensorType): TemperatureReading.Kind? {
    val channel = id.substringAfterLast(':')
    if (channel.endsWith("_input") && !channel.startsWith("temp")) return null
    val text = name.lowercase()
    fun chip(vararg prefixes: String) = prefixes.any(text::startsWith)
    return when {
        type == SensorType.DISK || type == SensorType.NVME || chip("nvme", "drivetemp") -> TemperatureReading.Kind.DRIVE
        type == SensorType.GPU || chip("amdgpu", "radeon", "nouveau", "i915", "xe-") -> TemperatureReading.Kind.GPU
        type == SensorType.CPU_PACKAGE || type == SensorType.CPU_CORE || chip("k10temp", "zenpower", "coretemp") || "cpu" in text ->
            TemperatureReading.Kind.CPU
        type == SensorType.MOTHERBOARD || type == SensorType.CHIPSET || type == SensorType.VRM || type == SensorType.AMBIENT ||
            chip("it8", "nct", "w83", "f71", "acpitz", "asus") -> TemperatureReading.Kind.BOARD
        else -> TemperatureReading.Kind.OTHER
    }
}

internal fun ArrayQuery.Data.toDomain(): StorageStatus {
    val kib = array.capacity.kilobytes
    val check = array.parityCheckStatus
    return StorageStatus(
        state = when (array.state) {
            ApiArrayState.STARTED -> ArrayState.STARTED
            ApiArrayState.STOPPED -> ArrayState.STOPPED
            else -> ArrayState.PROBLEM
        },
        rawState = array.state.rawValue,
        totalBytes = kib.total.kibToBytes(),
        usedBytes = kib.used.kibToBytes(),
        freeBytes = kib.free.kibToBytes(),
        parities = array.parities.map { it.diskFields.toDomain() }.filterNot { it.health == DiskHealth.EMPTY },
        disks = array.disks.map { it.diskFields.toDomain() }.filterNot { it.health == DiskHealth.EMPTY },
        pools = array.caches.map { it.diskFields.toDomain() }.filterNot { it.health == DiskHealth.EMPTY },
        parity = ParityStatus(
            phase = check.status.toPhase(),
            progressPercent = check.progress?.coerceIn(0, 100),
            speedMbPerSecond = check.speed?.takeIf { it.isNotBlank() && it != "0" },
            errors = check.errors,
            correcting = check.correcting,
            lastRun = parseInstant(check.date),
        ),
    )
}

private fun ParityCheckStatus.toPhase() = when (this) {
    ParityCheckStatus.NEVER_RUN -> ParityStatus.Phase.NEVER_RUN
    ParityCheckStatus.RUNNING -> ParityStatus.Phase.RUNNING
    ParityCheckStatus.PAUSED -> ParityStatus.Phase.PAUSED
    ParityCheckStatus.COMPLETED -> ParityStatus.Phase.COMPLETED
    ParityCheckStatus.CANCELLED -> ParityStatus.Phase.CANCELLED
    ParityCheckStatus.FAILED -> ParityStatus.Phase.FAILED
    else -> ParityStatus.Phase.UNKNOWN
}

/** Unraid schreibt das Tempo je nach Version als `138.9 MB/s` oder als Byte je Sekunde in den Verlauf. */
internal fun parseParitySpeed(text: String?): Long? {
    val (number, unit) = Regex("""^\s*([\d.]+)\s*([KMG]?)B?(?:/s)?\s*$""", RegexOption.IGNORE_CASE).find(text ?: return null)?.destructured ?: return null
    val value = number.toDoubleOrNull()?.takeIf { it > 0 } ?: return null
    return when (unit.uppercase()) {
        "K" -> value * 1_000
        "M" -> value * 1_000_000
        "G" -> value * 1_000_000_000
        // Die API nennt MB/s als Einheit. Kein Array prüft mit weniger als 100 kB/s, größere Zahlen sind also Byte.
        else -> if (value < 100_000) value * 1_000_000 else value
    }.toLong()
}

internal fun ParityHistoryQuery.Data.toDomain(): List<ParityRun> = parityHistory
    .map { ParityRun(parseInstant(it.date), it.duration?.takeIf { s -> s > 0 }?.toLong(), parseParitySpeed(it.speed), it.status.toPhase(), it.errors) }
    // Aus einer leeren Datei macht die API einen Eintrag ohne Inhalt.
    .filter { it.date != null }

/** Schnittstellen von Docker, VMs und Tunneln, die Unraid neben den eigenen Anschlüssen meldet. */
private val foreignInterface = Regex("(lo|veth|docker|br-|virbr|vnet|vhost|shim|tunl|sit|ip6|dummy|erspan|gre|teql|ifb|vibr|macvtap).*")

internal fun NetworkQuery.Data.toDomain(): List<NetworkInterface> {
    val info = info.networkInterfaces.associateBy { it.name }
    return metrics.network.filterNot { foreignInterface.matches(it.name) }.map {
        val known = info[it.name]
        NetworkInterface(
            name = it.name,
            address = known?.ipAddress?.takeIf(String::isNotBlank),
            up = when (it.operstate) { "up" -> true; "down" -> false; else -> null },
            // Brücken melden hier -1 oder einen erfundenen Wert.
            megabitsPerSecond = known?.speed?.takeIf { speed -> speed > 0 && !it.name.startsWith("br") },
            receivedBytes = it.bytesReceived,
            sentBytes = it.bytesSent,
            measuredAt = parseInstant(it.lastUpdated),
            mac = known?.macAddress?.let(MacAddress::parse)?.toString(),
        )
    }.sortedWith(compareBy({ it.address == null }, { it.up != true }, { it.name }))
}

/**
 * Rechnet den Durchsatz selbst aus. Die Werte der API gelten seit der letzten Abfrage durch irgendwen und sind
 * bei der ersten immer 0. Nach einer langen Pause oder einem zurückgesetzten Zähler gibt es keinen Wert.
 */
internal fun List<NetworkInterface>.withRates(previous: List<NetworkInterface>?): List<NetworkInterface> = map { current ->
    val old = previous?.firstOrNull { it.name == current.name } ?: return@map current
    val millis = java.time.Duration.between(old.measuredAt ?: return@map current, current.measuredAt ?: return@map current).toMillis()
    val received = current.receivedBytes - old.receivedBytes
    val sent = current.sentBytes - old.sentBytes
    if (millis !in 500..60_000 || received < 0 || sent < 0) current
    else current.copy(receivingPerSecond = received * 1000 / millis, sendingPerSecond = sent * 1000 / millis)
}

/** Fehlende Angaben ersetzt die API durch erfundene, etwa 100 % Ladung. Ohne Verbindung zur USV zählt deshalb keine. */
internal fun UpsQuery.Data.toDomain(): UpsStatus? = upsDevices.firstOrNull()?.let { device ->
    val words = device.status.uppercase().split(' ').toSet()
    val state = when {
        "COMMLOST" in words -> UpsStatus.State.DISCONNECTED
        "LOWBATT" in words -> UpsStatus.State.LOW_BATTERY
        "ONBATT" in words -> UpsStatus.State.ON_BATTERY
        "REPLACEBATT" in words -> UpsStatus.State.REPLACE_BATTERY
        "ONLINE" in words -> UpsStatus.State.ONLINE
        else -> UpsStatus.State.UNKNOWN
    }
    val connected = state != UpsStatus.State.DISCONNECTED
    UpsStatus(
        device.name, state, device.status,
        chargePercent = device.battery.chargeLevel.takeIf { connected && it in 0..100 },
        runtimeSeconds = device.battery.estimatedRuntime.takeIf { connected && it > 0 },
        loadPercent = device.power.loadPercentage.takeIf { connected && it >= 0 },
        watts = device.power.currentPower?.takeIf { connected }?.let(Math::round)?.toInt(),
    )
}

internal fun DiskFields.toDomain() = Disk(
    id = id,
    name = name?.takeIf { it.isNotBlank() } ?: device?.takeIf { it.isNotBlank() } ?: "#$idx",
    device = device?.takeIf { it.isNotBlank() },
    sizeBytes = size?.kibToBytes(),
    // Schlafende oder nicht eingehängte Platten melden 0. Das ist "unbekannt", nicht "leer".
    usedBytes = fsUsed?.takeIf { (fsSize ?: 0) > 0 }?.kibToBytes(),
    freeBytes = fsFree?.takeIf { (fsSize ?: 0) > 0 }?.kibToBytes(),
    fileSystem = fsType?.takeIf { it.isNotBlank() },
    temperatureCelsius = temp?.takeIf { it > 0 },
    spinning = isSpinning,
    errors = numErrors,
    health = diskHealth(status, color),
    rotational = rotational,
    comment = comment?.takeIf { it.isNotBlank() },
)

internal fun diskHealth(status: ArrayDiskStatus?, color: ArrayDiskFsColor?): DiskHealth = when (status) {
    ArrayDiskStatus.DISK_NP -> DiskHealth.EMPTY
    ArrayDiskStatus.DISK_NP_MISSING,
    ArrayDiskStatus.DISK_WRONG,
    ArrayDiskStatus.DISK_DSBL,
    ArrayDiskStatus.DISK_NP_DSBL,
    -> DiskHealth.ERROR
    ArrayDiskStatus.DISK_INVALID,
    ArrayDiskStatus.DISK_DSBL_NEW,
    ArrayDiskStatus.DISK_NEW,
    -> DiskHealth.WARNING
    ArrayDiskStatus.DISK_OK, null, ArrayDiskStatus.UNKNOWN__ -> when (color) {
        ArrayDiskFsColor.RED_ON, ArrayDiskFsColor.RED_OFF -> DiskHealth.ERROR
        ArrayDiskFsColor.YELLOW_ON, ArrayDiskFsColor.YELLOW_BLINK -> DiskHealth.WARNING
        ArrayDiskFsColor.GREEN_ON, ArrayDiskFsColor.GREEN_BLINK -> DiskHealth.OK
        else -> if (status == ArrayDiskStatus.DISK_OK) DiskHealth.OK else DiskHealth.UNKNOWN
    }
}

internal fun SharesQuery.Data.toDomain(): List<Share> = shares
    .map {
        Share(
            id = it.id,
            name = it.name ?: it.id,
            comment = it.comment?.takeIf(String::isNotBlank),
            usedBytes = it.used?.kibToBytes(),
            freeBytes = it.free?.kibToBytes(),
            usesCache = it.cache,
        )
    }
    .sortedBy { it.name.lowercase() }

/** Liest den benutzten Teil aus Angaben wie `123.4MiB / 62.7GiB`. */
internal fun parseMemoryUsage(text: String): Long? {
    val (number, unit) = Regex("""^\s*([\d.]+)\s*([KMGT]?)(i?)B""", RegexOption.IGNORE_CASE).find(text)
        ?.let { it.groupValues[1] to it.groupValues[2].uppercase() + it.groupValues[3].lowercase() } ?: return null
    val base = if (unit.endsWith("i")) 1024.0 else 1000.0
    val exponent = "KMGT".indexOf(unit.firstOrNull() ?: ' ') + 1
    return number.toDoubleOrNull()?.let { (it * Math.pow(base, exponent.toDouble())).toLong() }
}

private val terminalCodes = Regex("\u001B\\[[0-9;?]*[A-Za-z]")

/** Unraid lässt vor der Kennung des ersten Containers Steuerzeichen von `docker stats` stehen. */
internal fun ContainerStatsSubscription.Data.toDomain(): Pair<String, ContainerStats> =
    dockerContainerStats.id.replace(terminalCodes, "") to ContainerStats(
        cpuPercent = dockerContainerStats.cpuPercent,
        memoryBytes = parseMemoryUsage(dockerContainerStats.memUsage),
        memoryPercent = dockerContainerStats.memPercent,
    )

/** Die API liefert nur die Grenzwerte für Festplatten, nicht die eigenen Werte für SSDs. */
internal fun StorageStatus.withLimits(limits: TemperatureLimitsQuery.Display?): StorageStatus {
    fun List<Disk>.apply() = map {
        if (it.rotational == true && limits != null) {
            it.copy(warnTemperatureCelsius = limits.hot.takeIf { t -> t > 0 }, criticalTemperatureCelsius = limits.max?.takeIf { t -> t > 0 })
        } else {
            it
        }
    }
    return copy(parities = parities.apply(), disks = disks.apply(), pools = pools.apply())
}

private fun ApiContainerState.toDomain() = when (this) {
    ApiContainerState.RUNNING -> ContainerState.RUNNING
    ApiContainerState.PAUSED -> ContainerState.PAUSED
    ApiContainerState.EXITED -> ContainerState.STOPPED
    else -> ContainerState.UNKNOWN
}

private fun portText(publicPort: Int?, privatePort: Int?, type: String): String? =
    publicPort?.let { "$it → ${privatePort ?: "?"}/${type.lowercase()}" }

private fun containerName(names: List<String>, id: String) =
    names.firstOrNull()?.removePrefix("/")?.takeIf { it.isNotBlank() } ?: id.takeLast(12)

internal fun ContainerSizesQuery.Data.toDomain(): Map<String, ContainerSize> =
    docker?.containers.orEmpty().associate { it.id to ContainerSize(it.sizeRootFs, it.sizeRw, it.sizeLog) }

internal fun ContainersQuery.Data.toDomain(): List<Container> = docker?.containers.orEmpty()
    .map {
        Container(
            id = it.id,
            name = containerName(it.names, it.id),
            image = it.image,
            state = it.state.toDomain(),
            statusText = it.status,
            autoStart = it.autoStart,
            iconUrl = it.iconUrl?.takeIf(String::isNotBlank),
            webUiUrl = it.webUiUrl?.takeIf(::isWebUrl),
            updateAvailable = it.isUpdateAvailable,
            ports = it.ports.mapNotNull { p -> portText(p.publicPort, p.privatePort, p.type.rawValue) }.distinct(),
        )
    }
    .sortedBy { it.name.lowercase() }

internal fun ContainersBasicQuery.Data.toDomain(): List<Container> = docker?.containers.orEmpty()
    .map {
        Container(
            id = it.id,
            name = containerName(it.names, it.id),
            image = it.image,
            state = it.state.toDomain(),
            statusText = it.status,
            autoStart = it.autoStart,
            iconUrl = null,
            webUiUrl = null,
            updateAvailable = null,
            ports = it.ports.mapNotNull { p -> portText(p.publicPort, p.privatePort, p.type.rawValue) }.distinct(),
        )
    }
    .sortedBy { it.name.lowercase() }

/** Der Link stammt vom Server. Nur Webadressen öffnen, keine anderen Schemata. */
private fun isWebUrl(url: String) =
    url.startsWith("http://", ignoreCase = true) || url.startsWith("https://", ignoreCase = true)

internal fun ContainerLogsQuery.Data.toDomain(): List<LogLine> =
    docker?.logs?.lines.orEmpty().map { LogLine(it.timestamp, it.message) }

internal fun VirtualMachinesQuery.Data.toDomain(): List<VirtualMachine> = vms?.domains.orEmpty()
    .map {
        VirtualMachine(
            id = it.id,
            name = it.name ?: it.id,
            state = when (it.state) {
                ApiVmState.RUNNING, ApiVmState.IDLE, ApiVmState.SHUTDOWN -> VmState.RUNNING
                ApiVmState.PAUSED, ApiVmState.PMSUSPENDED -> VmState.PAUSED
                ApiVmState.SHUTOFF -> VmState.STOPPED
                ApiVmState.CRASHED -> VmState.CRASHED
                else -> VmState.UNKNOWN
            },
        )
    }
    .sortedBy { it.name.lowercase() }

internal fun NotificationSummaryQuery.Data.toDomain() = notifications.overview.unread.counts.let {
    NotificationCounts(alerts = it.alert, warnings = it.warning, infos = it.info)
}

private fun NotificationFields.toDomain() = ServerNotification(
    id = id,
    title = title,
    subject = subject,
    description = description,
    importance = when (importance) {
        NotificationImportance.ALERT -> Importance.ALERT
        NotificationImportance.WARNING -> Importance.WARNING
        else -> Importance.INFO
    },
    timestamp = parseInstant(timestamp),
    archived = type == NotificationType.ARCHIVE,
)

internal fun NotificationListQuery.Data.toDomain(): List<ServerNotification> = notifications.list
    .map { it.notificationFields.toDomain() }.sortedByDescending { it.timestamp ?: Instant.EPOCH }

internal fun AlertsQuery.Data.toDomain(): List<ServerNotification> =
    (notifications.alerts.map { it.notificationFields } + notifications.warnings.map { it.notificationFields })
        .map { it.toDomain() }.sortedByDescending { it.timestamp ?: Instant.EPOCH }
