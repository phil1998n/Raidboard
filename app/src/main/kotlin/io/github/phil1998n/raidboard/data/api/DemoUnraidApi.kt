// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.api

import io.github.phil1998n.raidboard.domain.*
import java.time.Duration
import java.time.Instant
import kotlin.math.sin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Ein erfundener Server, der auf Aktionen reagiert. Kommt ganz ohne Netzwerk aus. */
class DemoUnraidApi(private val now: () -> Instant = Instant::now) : UnraidApi {
    private val lock = Mutex()
    private val started = now()
    private val tb = 1_000_000_000_000L
    private val gb = 1_000_000_000L

    private var arrayStarted = true
    private var parity = ParityStatus(
        ParityStatus.Phase.COMPLETED, 100, null, 0, false, started.minus(Duration.ofDays(12)),
    )
    private var containers = listOf(
        container("adguard-home", "adguard/adguardhome:latest", ContainerState.RUNNING, update = false, "53 → 53/udp"),
        container("home-assistant", "homeassistant/home-assistant:stable", ContainerState.RUNNING, update = false, "8123 → 8123/tcp"),
        container("immich", "ghcr.io/immich-app/immich-server:release", ContainerState.RUNNING, update = true, "2283 → 2283/tcp"),
        container("jellyfin", "jellyfin/jellyfin:latest", ContainerState.RUNNING, update = true, "8096 → 8096/tcp"),
        container("nextcloud", "nextcloud:stable", ContainerState.RUNNING, update = false, "8443 → 443/tcp"),
        container("paperless-ngx", "paperlessngx/paperless-ngx:latest", ContainerState.RUNNING, update = false, "8000 → 8000/tcp"),
        container("mariadb", "mariadb:11", ContainerState.RUNNING, update = false, "3306 → 3306/tcp"),
        container("minecraft", "itzg/minecraft-server:latest", ContainerState.STOPPED, update = false),
    )
    private var vms = listOf(
        VirtualMachine("vm-1", "Home Assistant", VmState.RUNNING),
        VirtualMachine("vm-2", "Windows 11", VmState.STOPPED),
    )
    private var notifications = listOf(
        notification("n1", "Disk temperature", "Disk 3 is hot (49 °C)", Importance.WARNING, hours = 2),
        notification("n2", "Docker", "2 container updates available", Importance.INFO, hours = 9),
        notification("n3", "Parity check", "Finished without errors", Importance.INFO, hours = 288, archived = true),
    )

    override suspend fun identity() = ServerIdentity("Demo-Tower", "7.4.1", "4.37.16")

    override suspend fun permissions() = Permissions.ALL

    override suspend fun system(): SystemStatus {
        val seconds = Duration.between(started, now()).seconds.toDouble()
        return SystemStatus(
            hostname = "Demo-Tower",
            unraidVersion = "7.4.1",
            apiVersion = "4.37.16",
            cpuModel = "Intel Core i5-13500",
            bootedAt = started.minus(Duration.ofDays(23)),
            cpuPercent = 18 + 9 * sin(seconds / 7),
            memoryPercent = 41.5,
            memoryTotalBytes = 64 * gb,
            memoryAvailableBytes = 37 * gb,
        )
    }

    override suspend fun temperatures() = listOf(
        TemperatureReading("t1", "CPU", 46.0, TemperatureReading.Level.NORMAL, TemperatureReading.Kind.CPU),
        TemperatureReading("t2", "Mainboard", 34.0, TemperatureReading.Level.NORMAL, TemperatureReading.Kind.BOARD),
    )

    /** Schläft eine Platte, fehlt wie am echten Server die Temperatur. */
    private var asleep = setOf("disk2", "disk5")

    private fun spinnable(name: String, device: String, size: Long, used: Long?, temp: Int, health: DiskHealth = DiskHealth.OK, errors: Long = 0) =
        disk(name, device, size, used, temp.takeIf { name !in asleep }, spinning = name !in asleep, health = health, errors = errors)

    override suspend fun storage(): StorageStatus = lock.withLock {
        StorageStatus(
            state = if (arrayStarted) ArrayState.STARTED else ArrayState.STOPPED,
            rawState = if (arrayStarted) "STARTED" else "STOPPED",
            totalBytes = 60 * tb,
            usedBytes = 37 * tb,
            freeBytes = 23 * tb,
            parities = listOf(spinnable("parity", "sdb", 12 * tb, null, 38)),
            disks = listOf(
                spinnable("disk1", "sdc", 12 * tb, 9 * tb, 37),
                spinnable("disk2", "sdd", 12 * tb, 8 * tb, 35),
                spinnable("disk3", "sde", 12 * tb, 4 * tb, 49, health = DiskHealth.WARNING, errors = 3),
                spinnable("disk4", "sdf", 12 * tb, 10 * tb, 36),
                spinnable("disk5", "sdg", 12 * tb, 6 * tb, 35),
            ),
            pools = listOf(disk("cache", "nvme0n1", 2 * tb, 640 * gb, 42, spinning = true, rotational = false, fs = "zfs")),
            parity = parity,
        )
    }

    override suspend fun parityHistory() = listOf(12L to 76_300L, 102L to 75_900L, 194L to 81_200L, 285L to 76_100L).mapIndexed { index, (days, seconds) ->
        ParityRun(
            started.minus(Duration.ofDays(days)), seconds, 12 * tb / seconds,
            if (index == 2) ParityStatus.Phase.CANCELLED else ParityStatus.Phase.COMPLETED, 0,
        )
    }

    override suspend fun network(): List<NetworkInterface> {
        val at = now()
        val seconds = Duration.between(started, at).toMillis() / 1000.0
        return listOf(
            NetworkInterface("br0", "192.168.1.10", true, null, (4 * tb + seconds * 38_000_000).toLong(), (9 * tb + seconds * 6_400_000).toLong(), at),
            NetworkInterface("eth0", null, true, 2500, (4 * tb + seconds * 38_100_000).toLong(), (9 * tb + seconds * 6_500_000).toLong(), at),
        )
    }

    override suspend fun ups() = UpsStatus("Back-UPS ES 700G", UpsStatus.State.ONLINE, "ONLINE", 100, 41 * 60, 18, 73)

    override suspend fun plugins() = emptyList<String>()
    override suspend fun lastLogLine(file: String) = null
    override suspend fun alerts() = notifications(archived = false).filter { it.importance != Importance.INFO }

    override suspend fun shares() = listOf(
        Share("s1", "appdata", "Container", 180 * gb, 1360 * gb, true),
        Share("s2", "backup", null, 5 * tb, 7 * tb, false),
        Share("s3", "media", "Filme und Serien", 14 * tb, 8 * tb, true),
    )

    override suspend fun containers() = lock.withLock { containers }

    override suspend fun containerSizes() = containers.mapIndexed { index, container ->
        val own = (index * 37 % 11 + 1) * 6_400_000L
        container.id to ContainerSize(own + (index * 53 % 9 + 2) * 140_000_000L, own, if (index == 1) 1_340_000_000 else (index * 29 % 7 + 1) * 1_300_000L)
    }.toMap()

    override suspend fun containerLogs(id: String, lines: Int) = List(12) {
        LogLine(started.minusSeconds((12L - it) * 30).toString(), "demo: request ${it + 1} handled in ${20 + it * 3} ms")
    }

    override fun containerStats() = flow {
        while (true) {
            val seconds = Duration.between(started, now()).seconds.toDouble()
            containers().forEachIndexed { index, container ->
                if (container.state == ContainerState.RUNNING) {
                    val memory = (180 + 210L * index) * 1_000_000
                    val cpu = 1.5 + index + index * sin(seconds / 5 + index) / 2
                    emit(container.id to ContainerStats(cpu, memory, memory * 100.0 / (64 * gb)))
                }
            }
            delay(2_000)
        }
    }

    override suspend fun virtualMachines() = lock.withLock { vms }

    override suspend fun unreadCounts() = lock.withLock {
        val unread = notifications.filterNot { it.archived }
        NotificationCounts(
            alerts = unread.count { it.importance == Importance.ALERT },
            warnings = unread.count { it.importance == Importance.WARNING },
            infos = unread.count { it.importance == Importance.INFO },
        )
    }

    override suspend fun notifications(archived: Boolean) = lock.withLock {
        notifications.filter { it.archived == archived }
    }

    override suspend fun run(action: ServerAction) {
        delay(600)
        lock.withLock {
            when (action) {
                is ServerAction.StartArray -> arrayStarted = true
                ServerAction.StopArray -> arrayStarted = false
                ServerAction.RestartServer -> arrayStarted = true
                ServerAction.ShutDownServer -> arrayStarted = false
                is ServerAction.StartParityCheck -> parity =
                    ParityStatus(ParityStatus.Phase.RUNNING, 3, "184", 0, action.correct, now())
                ServerAction.PauseParityCheck -> parity = parity.copy(phase = ParityStatus.Phase.PAUSED)
                ServerAction.ResumeParityCheck -> parity = parity.copy(phase = ParityStatus.Phase.RUNNING)
                ServerAction.CancelParityCheck -> parity = parity.copy(phase = ParityStatus.Phase.CANCELLED)
                is ServerAction.ContainerAction -> containers = containers.map {
                    if (it.id == action.id) it.after(action.kind) else it
                }
                is ServerAction.ContainerBatch -> throw ApiFailure.Unsupported()
                // Dauert auch in echt, und so ist die Animation zu sehen.
                ServerAction.CheckForUpdates -> delay(1_500)
                ServerAction.UpdateAllContainers -> containers = containers.map { it.copy(updateAvailable = false) }
                is ServerAction.VmAction -> vms = vms.map {
                    if (it.id == action.id) it.copy(state = stateAfter(action.kind)) else it
                }
                is ServerAction.ArchiveNotification -> notifications = notifications.map {
                    if (it.id == action.id) it.copy(archived = true) else it
                }
                ServerAction.StartMover -> Unit
                is ServerAction.SpinDisk -> asleep = if (action.up) asleep - action.name else asleep + action.name
                is ServerAction.SpinAllDisks -> asleep = if (action.up) emptySet() else setOf("parity", "disk1", "disk2", "disk3", "disk4", "disk5")
                ServerAction.ArchiveAllNotifications -> notifications = notifications.map { it.copy(archived = true) }
            }
        }
    }

    private fun Container.after(kind: ServerAction.ContainerAction.Kind) = when (kind) {
        ServerAction.ContainerAction.Kind.STOP -> copy(state = ContainerState.STOPPED, statusText = "Exited (0)")
        ServerAction.ContainerAction.Kind.PAUSE -> copy(state = ContainerState.PAUSED, statusText = "Paused")
        ServerAction.ContainerAction.Kind.UPDATE -> copy(updateAvailable = false)
        else -> copy(state = ContainerState.RUNNING, statusText = "Up 1 second")
    }

    private fun stateAfter(kind: ServerAction.VmAction.Kind) = when (kind) {
        ServerAction.VmAction.Kind.STOP, ServerAction.VmAction.Kind.FORCE_STOP -> VmState.STOPPED
        ServerAction.VmAction.Kind.PAUSE -> VmState.PAUSED
        else -> VmState.RUNNING
    }

    private fun container(name: String, image: String, state: ContainerState, update: Boolean, vararg ports: String) =
        Container(
            id = "demo-$name", name = name, image = image, state = state,
            statusText = if (state == ContainerState.RUNNING) "Up 3 days" else "Exited (0) 5 days ago",
            autoStart = state == ContainerState.RUNNING, iconUrl = null, webUiUrl = null,
            updateAvailable = update, ports = ports.toList(),
        )

    private fun disk(
        name: String, device: String, size: Long, used: Long?, temp: Int?, spinning: Boolean,
        health: DiskHealth = DiskHealth.OK, errors: Long = 0, rotational: Boolean = true, fs: String = "xfs",
    ) = Disk(
        id = name, name = name, device = device, sizeBytes = size, usedBytes = used, freeBytes = used?.let { size - it },
        fileSystem = fs.takeIf { used != null }, temperatureCelsius = temp, spinning = spinning, errors = errors,
        health = health, rotational = rotational, comment = null,
        warnTemperatureCelsius = 45.takeIf { rotational }, criticalTemperatureCelsius = 55.takeIf { rotational },
    )

    private fun notification(
        id: String, title: String, text: String, importance: Importance, hours: Long, archived: Boolean = false,
    ) = ServerNotification(id, title, text, "", importance, started.minus(Duration.ofHours(hours)), archived)
}
