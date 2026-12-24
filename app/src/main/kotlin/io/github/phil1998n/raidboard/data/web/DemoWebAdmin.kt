// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.web

import io.github.phil1998n.raidboard.domain.Allocation
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.BrowserSession
import io.github.phil1998n.raidboard.domain.ContainerStats
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.ShareExport
import io.github.phil1998n.raidboard.domain.ShareSettings
import io.github.phil1998n.raidboard.domain.UnencryptedConsent
import io.github.phil1998n.raidboard.domain.WebAdmin
import java.io.OutputStream
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow

/** Verwaltung des Demo-Servers. Ändert nur Werte im Speicher. */
class DemoWebAdmin(private val isViewOnly: () -> Boolean = { false }) : WebAdmin {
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
