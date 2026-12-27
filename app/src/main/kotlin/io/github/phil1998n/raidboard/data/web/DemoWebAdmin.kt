// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.web

import io.github.phil1998n.raidboard.data.plugin.DemoPlugin
import io.github.phil1998n.raidboard.domain.Allocation
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.BrowserSession
import io.github.phil1998n.raidboard.domain.ContainerStats
import io.github.phil1998n.raidboard.domain.PluginAnswer
import io.github.phil1998n.raidboard.domain.PluginCommand
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.ShareExport
import io.github.phil1998n.raidboard.domain.ShareSettings
import io.github.phil1998n.raidboard.domain.SmartAttribute
import io.github.phil1998n.raidboard.domain.SmartReport
import io.github.phil1998n.raidboard.domain.UnencryptedConsent
import io.github.phil1998n.raidboard.domain.WebAdmin
import java.io.OutputStream
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow

/** Verwaltung des Demo-Servers. Ändert nur Werte im Speicher. */
class DemoWebAdmin(private val plugin: DemoPlugin = DemoPlugin(), private val isViewOnly: () -> Boolean = { false }) : WebAdmin {
    private val shares = ConcurrentHashMap(
        listOf(
            ShareSettings("appdata", "Container", primaryPool = "cache", floorKilobytes = 50_000_000),
            ShareSettings("backup", floorKilobytes = 100_000_000, allocation = Allocation.MOST_FREE, splitLevel = "1"),
            ShareSettings("media", "Filme und Serien", "cache", ShareSettings.Secondary.Array, floorKilobytes = 200_000_000, splitLevel = "2"),
        ).associateBy { it.name },
    )
    private val exports = ConcurrentHashMap(
        mapOf(
            "appdata" to ShareExport(ShareExport.OFF, ShareExport.Security.PRIVATE, "auto", ""),
            "backup" to ShareExport("eh", ShareExport.Security.PRIVATE, "auto", ""),
            "media" to ShareExport("e", ShareExport.Security.SECURE, "auto", ""),
        ),
    )

    override val signedIn = MutableStateFlow(true)
    override suspend fun address() = UnencryptedConsent(Server.demo().local, 0)
    override suspend fun signIn(password: String, remember: Boolean, allowUnencrypted: UnencryptedConsent?) = Unit
    override suspend fun requireSignIn() = control()
    override suspend fun signOut() = Unit
    override suspend fun reboot() = control()
    override suspend fun shutDown() = control()
    override suspend fun checkForUpdates() = control()
    override suspend fun nutUps() = null

    override suspend fun plugin(command: PluginCommand): PluginAnswer {
        control()
        return plugin.run(command)
    }

    @Volatile private var moverUntil = 0L
    override suspend fun moverRunning() = System.nanoTime() < moverUntil
    override suspend fun startMover() {
        control()
        moverUntil = System.nanoTime() + 20_000_000_000
    }

    /** Den Zustand der Platten hält die nachgestellte API. */
    override suspend fun spin(disk: String?, up: Boolean) = control()

    override suspend fun smart(disk: String, device: String): SmartReport {
        control()
        if (device.startsWith("nvme")) return SmartReport(
            true, "Samsung SSD 990 PRO 2TB", "DEMO-NVME", "4B2QJXD7",
            listOf(
                SmartAttribute(null, "Critical warning", "0x00"), SmartAttribute(null, "Temperature", "42 Celsius"),
                SmartAttribute(null, "Available spare", "100%"), SmartAttribute(null, "Percentage used", "3%"),
                SmartAttribute(null, "Data units written", "48,210,337 [24.6 TB]"), SmartAttribute(null, "Power on hours", "9,412 (1y, 27d, 4h)"),
                SmartAttribute(null, "Unsafe shutdowns", "11"), SmartAttribute(null, "Media and data integrity errors", "0"),
            ),
        )
        val worn = disk == "disk3"
        val warning = if (worn) SmartAttribute.Level.WARNING else SmartAttribute.Level.NORMAL
        return SmartReport(
            true, "WDC WD120EFBX-68B0EN0", "DEMO-${disk.uppercase()}", "85.00A85",
            listOf(
                SmartAttribute(1, "Raw read error rate", if (worn) "3" else "0", 100, 100, 16),
                SmartAttribute(4, "Start stop count", "412", 100, 100, 0),
                SmartAttribute(5, "Reallocated sector count", if (worn) "8" else "0", 100, 100, 5, warning),
                SmartAttribute(9, "Power on hours", "26412 (3y, 5d, 12h)", 97, 97, 0),
                SmartAttribute(12, "Power cycle count", "38", 100, 100, 0),
                SmartAttribute(194, "Temperature celsius", if (worn) "49" else "37", 135, 106, 0, warning),
                SmartAttribute(197, "Current pending sector", if (worn) "2" else "0", 100, 100, 0, warning),
                SmartAttribute(198, "Offline uncorrectable", "0", 100, 100, 0),
                SmartAttribute(199, "UDMA CRC error count", "0", 200, 200, 0),
            ),
        )
    }

    override suspend fun share(name: String) = shares[name] ?: throw ApiFailure.NotApplied()

    override suspend fun saveShare(original: ShareSettings?, changed: ShareSettings) {
        control()
        if (shares[original?.name ?: changed.name] != original) throw ApiFailure.ChangedMeanwhile()
        shares[changed.name] = changed
    }

    override suspend fun shareExport(name: String) = exports[name] ?: ShareExport(ShareExport.OFF, ShareExport.Security.PUBLIC, "auto", "")

    override suspend fun saveShareExport(name: String, original: ShareExport, changed: ShareExport) {
        control()
        exports[name] = changed
    }

    /** Hinter der Demo steht keine Weboberfläche. */
    override suspend fun browserSession(): BrowserSession = throw ApiFailure.Unsupported("demo")
    override fun containerStats() = emptyFlow<Pair<String, ContainerStats>>()
    override suspend fun download(url: String, target: OutputStream) = throw ApiFailure.Unsupported("demo")

    private fun control() {
        if (isViewOnly()) throw ApiFailure.MissingPermission()
    }
}
