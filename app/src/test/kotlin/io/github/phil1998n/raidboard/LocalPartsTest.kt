// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.api.ApiVersion
import io.github.phil1998n.raidboard.data.auth.AuthorizationFlow
import io.github.phil1998n.raidboard.data.poll
import io.github.phil1998n.raidboard.data.store.AppStore
import io.github.phil1998n.raidboard.data.store.OverviewArea
import io.github.phil1998n.raidboard.data.store.SecretCipher
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.ui.components.formatBytes
import java.net.HttpURLConnection
import java.net.URI
import java.util.Locale
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.filterNot
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith

object ReversingCipher : SecretCipher {
    override fun encrypt(plain: String) = "x" + plain.reversed()
    override fun decrypt(encrypted: String) = encrypted.removePrefix("x").reversed()
}

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class LocalPartsTest {
    @get:Rule val folder = TemporaryFolder()

    private fun get(url: String): Int = (URI(url).toURL().openConnection(java.net.Proxy.NO_PROXY) as HttpURLConnection).responseCode

    @Test fun authorizationAcceptsOnlyTheMatchingState() = runBlocking {
        AuthorizationFlow("fertig").use { flow ->
            val page = flow.authorizationUrl("https://tower.local", allowControl = false).toHttpUrl()
            assertEquals("/ApiKeyAuthorize", page.encodedPath)
            assertEquals("role:viewer", page.queryParameter("scopes"))
            val redirect = page.queryParameter("redirect_uri")!!
            assertTrue(redirect.startsWith("http://localhost:"))
            val local = redirect.replace("localhost", "127.0.0.1")
            val key = async(Dispatchers.IO) { flow.awaitKey() }
            assertEquals(404, get("$local?api_key=evil&state=wrong"))
            assertEquals(404, get("$local?api_key=evil"))
            assertFalse(key.isCompleted)
            assertEquals(200, get("$local?api_key=good&state=${page.queryParameter("state")}"))
            assertEquals("good", withTimeout(5_000) { key.await() })
        }
    }

    @Test fun controlScopesAreOnlyRequestedWhenWanted() = AuthorizationFlow("").use { flow ->
        val scopes = flow.authorizationUrl("http://tower", allowControl = true).toHttpUrl().queryParameter("scopes")!!
        assertTrue("docker:update" in scopes)
        assertFalse("admin" in scopes)
    }

    @Test fun storeKeepsServersAndNeverWritesThePlainKey() = runBlocking {
        val file = folder.newFile().also { it.delete() }
        val store = AppStore(file, ReversingCipher)
        val server = Server("1", "Tower", ServerAddress("https://a", "AA"), ServerAddress("https://b"), "my-key")
        store.saveServer(server, activate = true)
        store.setLockEnabled(true)
        assertFalse("my-key" in file.readText())
        val reopened = AppStore(file, ReversingCipher).also { it.load() }.data.value!!
        assertEquals(server, reopened.activeServer)
        assertTrue(reopened.lockEnabled)
        assertFalse("my-key" in server.toString())
    }

    @Test fun theOverviewLayoutSurvivesUnknownAndMissingNames() = runBlocking {
        val file = folder.newFile().also { it.delete() }
        assertEquals(OverviewArea.entries, AppStore(file, ReversingCipher).also { it.load() }.data.value!!.overviewOrder)
        file.writeText("""{"overviewOrder":["TEMPERATURES","FUTURE","SERVER","SERVER","USAGE"],"hiddenOverview":["UPS","FUTURE"]}""")
        val data = AppStore(file, ReversingCipher).also { it.load() }.data.value!!
        assertEquals(OverviewArea.entries.toSet(), data.overviewOrder.toSet())
        assertEquals(OverviewArea.entries.size, data.overviewOrder.size)
        assertEquals(listOf("TEMPERATURES", "HARDWARE", "PLANS", "SERVER", "STATUS", "USAGE", "PARITY"), data.overviewOrder.take(7).map { it.name })
        assertEquals(setOf(OverviewArea.UPS), data.hiddenOverview)
    }

    @Test fun anUnreadableKeyKeepsTheServerAndItsStoredKey() = runBlocking {
        val file = folder.newFile().also { it.delete() }
        AppStore(file, ReversingCipher).saveServer(Server("1", "T", ServerAddress("https://a"), apiKey = "k1"))
        val broken = object : SecretCipher by ReversingCipher {
            override fun decrypt(encrypted: String): String = error("keystore lost")
        }
        val store = AppStore(file, broken).also { it.load() }
        val server = store.data.value!!.servers.single()
        assertNull(server.apiKey)
        store.saveServer(server.copy(name = "Neu"))
        assertEquals("k1", AppStore(file, ReversingCipher).also { it.load() }.data.value!!.servers.single().apiKey)
    }

    @Test fun pollingMarksOldValuesAsStale() = runTest {
        var calls = 0
        val states = poll(5.seconds) { if (++calls == 2) throw ApiFailure.Timeout() else calls }
            .filterNot { it.refreshing }.take(3).toList()
        assertEquals(1, states[0].data)
        assertFalse(states[0].isStale)
        assertTrue(states[1].isStale)
        assertEquals("der alte Zeitstempel bleibt", states[0].updatedAt, states[1].updatedAt)
        assertEquals(3, states[2].data)
        assertFalse(states[2].isStale)
    }

    @Test fun comparesVersions() {
        assertTrue(ApiVersion.parse("4.37.16+abc")!! > ApiVersion.SAFE_TEMPERATURES)
        assertTrue(ApiVersion.parse("v4.9.0")!! < ApiVersion.SAFE_TEMPERATURES)
        assertNull(ApiVersion.parse("dev"))
        assertNull(ApiVersion.parse(null))
    }

    @Test fun formatsLikeTheWebGui() {
        assertEquals("12 TB", formatBytes(12_000_000_000_000, Locale.GERMANY))
        assertEquals("23,8 TB", formatBytes(23_800_000_000_000, Locale.GERMANY))
        assertEquals("640 GB", formatBytes(640_000_000_000, Locale.US))
        assertEquals("0 B", formatBytes(0, Locale.US))
    }
}
