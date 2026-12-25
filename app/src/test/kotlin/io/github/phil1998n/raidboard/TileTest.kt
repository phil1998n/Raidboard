// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.content.Context
import android.net.ConnectivityManager
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.background.BackgroundAccess
import io.github.phil1998n.raidboard.background.HomeNetwork
import io.github.phil1998n.raidboard.background.HttpConsent
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.data.api.DemoUnraidApi
import io.github.phil1998n.raidboard.data.net.sha256
import io.github.phil1998n.raidboard.data.store.Part
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.tile.ServerTile
import io.github.phil1998n.raidboard.tile.ServerTileContent
import io.github.phil1998n.raidboard.tile.TileContent
import java.time.Instant
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf

/** Was die Kachel in den Schnelleinstellungen zeigt und wann sie nichts fragt. */
@RunWith(AndroidJUnit4::class)
class TileTest {
    @get:Rule val folder = TemporaryFolder()
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val unraid = FakeUnraid()
    private var consents = emptyList<HttpConsent>()
    private lateinit var container: AppContainer
    private lateinit var tile: ServerTileContent

    @Before fun start() {
        container = AppContainer(folder.root, ReversingCipher)
        tile = ServerTileContent(context, container, BackgroundAccess(HomeNetwork(connectivity), container.networkGeneration)) { consents }
        connectivity.useWifi("192.168.178.1")
    }

    @After fun stop() = unraid.close()

    private suspend fun load(phoneLocked: Boolean = false): List<TileContent> = tile.load(phoneLocked).toList()

    private suspend fun https() {
        val certificate = HeldCertificate.Builder().commonName("tower.local").build()
        unraid.server.useHttps(HandshakeCertificates.Builder().heldCertificate(certificate).build().sslSocketFactory())
        unraid.server.start()
        container.store.saveServer(Server("1", "Tower", ServerAddress(unraid.url, certificate.certificate.sha256()), apiKey = "secret-key"), activate = true)
    }

    @Test fun showsTheStateOfTheChosenServer() = runBlocking {
        assertEquals("No server", load().single().text)
        https()
        assertEquals(TileContent("Tower", "75 % used", true), load().last())
        unraid.arrayState = "STOPPED"
        assertEquals(TileContent("Tower", "Array stopped", false), load().last())
        assertEquals("nur lesende Abfragen", setOf("Array", "TemperatureLimits"), unraid.operations.toSet())
        unraid.server.close()
        assertEquals(TileContent("Tower", "Not reachable", false), load().last())
    }

    @Test fun staysEmptyWhileLocked() = runBlocking {
        https()
        assertFalse(load(phoneLocked = true).single().toString().contains("Tower"))
        container.store.setLockEnabled(true)
        assertEquals("App is locked", load().single().text)
        assertEquals(emptyList<String>(), unraid.operations.toList())
    }

    @Test fun overHttpItOnlyAsksWhereThatIsAlreadyAllowed() = runBlocking {
        unraid.server.start()
        container.store.saveServer(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"), activate = true)
        assertEquals("Open app", load().last().text)
        consents = listOf(HttpConsent("salt", "ein anderes Netz"))
        load()
        assertEquals(emptyList<String>(), unraid.operations.toList())
        val consent = HttpConsent("salt", HomeNetwork(connectivity).fingerprint("salt")!!)
        consents += consent
        assertEquals("75 % used", load().last().text)
        unraid.operations.clear()
        connectivity.useWifi("192.168.1.1")
        load()
        assertEquals("im fremden Netz", emptyList<String>(), unraid.operations.toList())
    }

    @Test fun oldValuesKeepTheirTime() = runBlocking {
        unraid.server.start()
        val server = Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key")
        container.store.saveServer(server, activate = true)
        container.lastSeen.keep("1", Part.STORAGE, Section(DemoUnraidApi().storage(), Instant.now().minusSeconds(3600)))
        val content = load().single()
        assertFalse("alt ist nie grün", content.good)
        assertTrue(content.text, Regex(".+, \\d+:\\d\\d.*").matches(content.text))
    }

    @Test fun theServiceStartsAndStops() {
        val service = Robolectric.buildService(ServerTile::class.java).create().get()
        service.onStartListening()
        service.onStopListening()
    }
}
