// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.ActionResult
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.net.sha256
import io.github.phil1998n.raidboard.data.web.PasswordStore
import io.github.phil1998n.raidboard.data.web.WebSession
import io.github.phil1998n.raidboard.data.web.toForm
import io.github.phil1998n.raidboard.data.web.toShareSettings
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.domain.ShareSettings.Secondary
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import mockwebserver3.MockResponse
import mockwebserver3.SocketEffect
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class WebSessionTest {
    private class Memory(var saved: String? = null) : PasswordStore {
        override suspend fun read() = saved
        override suspend fun write(password: String?) { saved = password }
    }

    private val unraid = FakeUnraid()
    private val web get() = unraid.web
    private val certificate = HeldCertificate.Builder().commonName("localhost").addSubjectAlternativeName("localhost").build()
    private var viewOnly = false

    @Before fun start() {
        unraid.server.useHttps(HandshakeCertificates.Builder().heldCertificate(certificate).build().sslSocketFactory())
        unraid.server.start()
    }

    @After fun stop() = unraid.close()

    private fun session(store: PasswordStore = Memory(), pin: String? = certificate.certificate.sha256()): WebSession {
        val api = GraphQlUnraidApi(Server("s", "Tower", ServerAddress(unraid.url, pin), apiKey = "secret-key"))
        return WebSession(api::http, store, { viewOnly })
    }

    @Test fun nothingWorksWithoutSigningIn() {
        val session = session()
        assertFails<ApiFailure.SignInRequired> { session.reboot() }
        assertFails<ApiFailure.SignInRequired> { session.share("media") }
        assertTrue(web.signIns.isEmpty() && web.changes.isEmpty())
    }

    @Test fun sendsPowerCommandsExactlyOnce(): Unit = runBlocking {
        val session = session()
        session.signIn("rootpass", remember = false)
        assertTrue(session.signedIn.value)
        session.reboot()
        session.shutDown()
        assertEquals(
            listOf("/webGui/include/Boot.php" to mapOf("cmd" to "reboot"), "/webGui/include/Boot.php" to mapOf("cmd" to "shutdown")),
            web.changes.toList(),
        )
    }

    @Test fun neverRepeatsAPowerCommandWhenTheConnectionDrops(): Unit = FakeUnraid().use { plain ->
        plain.server.start()
        val api = GraphQlUnraidApi(Server("s", "Tower", ServerAddress(plain.url), apiKey = "secret-key"))
        val session = WebSession(api::http)
        runBlocking { session.signIn("rootpass", remember = false, allowUnencrypted = UnencryptedConsent(ServerAddress(plain.url), 0)) }
        plain.web.changeAnswer = { MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build() }
        assertFails<ApiFailure.OutcomeUnknown> { session.reboot() }
        assertEquals(1, plain.web.changes.size)
    }

    @Test fun viewOnlyBlocksEveryChange(): Unit = runBlocking {
        val session = session()
        session.signIn("rootpass", remember = false)
        viewOnly = true
        val media = session.share("media")
        assertFails<ApiFailure.MissingPermission> { session.reboot() }
        assertFails<ApiFailure.MissingPermission> { session.saveShare(media, media.copy(comment = "x")) }
        assertFails<ApiFailure.MissingPermission> { session.browserSession() }
        assertTrue(web.changes.isEmpty())
    }

    @Test fun wrongPasswordsAreReportedAndNeverRetried() {
        val store = Memory()
        val session = session(store)
        assertFails<ApiFailure.PasswordRejected> { session.signIn("a", remember = true) }
        assertNull(store.saved)
        assertFails<ApiFailure.PasswordRejected> { session.signIn("b", remember = true) }
        assertFails<ApiFailure.SignInBlocked> { session.signIn("c", remember = true) }
        assertFails<ApiFailure.SignInBlocked> { session.signIn("rootpass", remember = true) }
        assertEquals(4, web.signIns.size)
        assertFalse(session.signedIn.value)
    }

    @Test fun rememberedPasswordRenewsTheSessionAndIsForgottenWhenWrong(): Unit = runBlocking {
        val store = Memory()
        val session = session(store)
        session.signIn("rootpass", remember = true)
        assertEquals("rootpass", store.saved)
        web.session = null
        assertEquals("media", session.share("media").name)
        assertEquals(2, web.signIns.size)
        store.saved = "outdated"
        web.session = null
        assertFails<ApiFailure.PasswordRejected> { session.share("media") }
        assertNull(store.saved)
        assertFails<ApiFailure.SignInRequired> { session.share("media") }
        assertEquals(3, web.signIns.size)
    }

    @Test fun signingOutEndsTheSessionOnTheServer(): Unit = runBlocking {
        val store = Memory()
        val session = session(store)
        session.signIn("rootpass", remember = true)
        session.signOut()
        assertNull(web.session)
        assertNull(store.saved)
        assertFalse(session.signedIn.value)
    }

    @Test fun neverSendsThePasswordToAnUnknownCertificate() {
        assertFails<ApiFailure.CertificateUntrusted> { session(pin = null).signIn("rootpass", remember = true) }
        assertTrue(web.signIns.isEmpty())
    }

    @Test fun asksBeforeSendingThePasswordUnencrypted(): Unit = FakeUnraid().use { plain ->
        plain.server.start()
        val store = Memory()
        val api = GraphQlUnraidApi(Server("s", "Tower", ServerAddress(plain.url), apiKey = "secret-key"))
        val session = WebSession(api::http, store)
        assertFails<ApiFailure.PasswordUnencrypted> { session.signIn("rootpass", remember = true) }
        // Das Ja gilt nur für die Adresse, die dabei zu sehen war.
        assertFails<ApiFailure.PasswordUnencrypted> { session.signIn("rootpass", remember = true, allowUnencrypted = UnencryptedConsent(ServerAddress("http://192.168.1.9"), 0)) }
        assertTrue(plain.web.signIns.isEmpty())
        runBlocking { session.signIn("rootpass", remember = true, allowUnencrypted = UnencryptedConsent(ServerAddress(plain.url), 0)) }
        assertNull("über HTTP wird nichts gemerkt", store.saved)
        store.saved = "rootpass"
        plain.web.session = null
        assertFails<ApiFailure.SignInRequired> { session.reboot() }
        assertEquals(1, plain.web.signIns.size)
    }

    @Test fun savesAShareAndChecksTheResult(): Unit = runBlocking {
        val session = session()
        session.signIn("rootpass", remember = false)
        val media = session.share("media")
        assertEquals(
            ShareSettings("media", "Filme", "cache", Secondary.Array, false, 1_000_000, Allocation.HIGH_WATER, "2", setOf("disk1", "disk2")),
            media,
        )
        val changed = media.copy(comment = "Filme & Serien", moverToPrimary = true, include = setOf("disk1"))
        session.saveShare(media, changed)
        assertEquals(changed, session.share("media"))
        val sent = web.changes.single().second
        assertEquals("prefer", sent["shareUseCache"])
        assertEquals("Apply", sent["cmdEditShare"])
        assertEquals("media", sent["shareNameOrig"])
        // Der Stand auf dem Server ist jetzt ein anderer als der alte.
        assertFails<ApiFailure.ChangedMeanwhile> { session.saveShare(media, media.copy(comment = "alt")) }
        web.ignoresChanges = true
        assertFails<ApiFailure.NotApplied> { session.saveShare(changed, changed.copy(comment = "neu")) }
    }

    @Test fun createsAShareButNeverOverwritesOne(): Unit = runBlocking {
        val session = session()
        session.signIn("rootpass", remember = false)
        session.saveShare(null, ShareSettings("fotos", primaryPool = "cache"))
        val sent = web.changes.single().second
        assertEquals("Add Share", sent["cmdEditShare"])
        assertEquals("", sent["shareNameOrig"])
        assertEquals("only", sent["shareUseCache"])
        assertFails<ApiFailure.ChangedMeanwhile> { session.saveShare(null, ShareSettings("media")) }
    }

    @Test fun changesTheNetworkExport(): Unit = runBlocking {
        val session = session()
        session.signIn("rootpass", remember = false)
        val old = session.shareExport("media")!!
        val new = old.with(enabled = true, hidden = true).copy(security = ShareExport.Security.PRIVATE)
        session.saveShareExport("media", old, new)
        assertEquals("eh", web.exports.getValue("media")["export"])
        assertEquals(new, session.shareExport("media"))
        assertNull(session.shareExport("gibt-es-nicht"))
        assertEquals("eth", ShareExport("et", ShareExport.Security.PUBLIC, "auto", "100").with(enabled = true, hidden = true).mode)
    }

    /** Alle Speicherarten von Unraid müssen unverändert hin und zurück kommen. */
    @Test fun keepsEveryStorageMode() {
        val modes = listOf(
            Triple("no", "", "") to ShareSettings("a"),
            Triple("only", "cache", "") to ShareSettings("a", primaryPool = "cache"),
            Triple("yes", "cache", "") to ShareSettings("a", primaryPool = "cache", secondary = Secondary.Array),
            Triple("prefer", "cache", "") to ShareSettings("a", primaryPool = "cache", secondary = Secondary.Array, moverToPrimary = true),
            Triple("yes", "cache", "hdd") to ShareSettings("a", primaryPool = "cache", secondary = Secondary.Pool("hdd")),
            Triple("prefer", "cache", "hdd") to ShareSettings("a", primaryPool = "cache", secondary = Secondary.Pool("hdd"), moverToPrimary = true),
        )
        for ((stored, expected) in modes) {
            val (useCache, pool, pool2) = stored
            val read = mapOf("name" to "a", "useCache" to useCache, "cachePool" to pool, "cachePool2" to pool2).toShareSettings()
            assertEquals(expected, read)
            val form = read.toForm(isNew = false)
            assertEquals(stored, Triple(form["shareUseCache"], form["shareCachePool"], form["shareCachePool2"]))
        }
    }

    @Test fun usageComesFromTheWebInterfaceWhenTheApiIsSilent() = runBlocking {
        unraid.silentStats = true
        val server = Server("s", "Tower", ServerAddress(unraid.url, certificate.certificate.sha256()), apiKey = "secret-key")
        val api = GraphQlUnraidApi(server, statsTimeout = 500.milliseconds)
        val connection = ServerConnection(server, this, { viewOnly }, api = api)
        suspend fun failure() = runCatching { connection.containerStats().first() }.exceptionOrNull() as ApiFailure.NoStats
        assertTrue(failure().signInHelps)

        connection.web.signIn(web.password, remember = false)
        repeat(2) {
            // Weder der alte gespeicherte Wert noch die Fehlerzeile von Docker darf auftauchen.
            assertEquals("c1" to ContainerStats(12.5, 1_610_612_736, 25.0), withTimeout(10_000) { connection.containerStats().first() })
        }
        viewOnly = true
        assertFalse(failure().signInHelps)
        api.close()
    }

    @Test fun checksForUpdatesOnTheServer() = runBlocking {
        val server = Server("s", "Tower", ServerAddress(unraid.url, certificate.certificate.sha256()), apiKey = "secret-key")
        unraid.permissions = """[{"resource":"DOCKER","actions":["READ_ANY","UPDATE_ANY"]}]"""
        val api = GraphQlUnraidApi(server)
        val connection = ServerConnection(server, this, { viewOnly }, api = api)
        connection.refreshPermissions()
        suspend fun check(): ActionResult = coroutineScope {
            val result = async(start = CoroutineStart.UNDISPATCHED) { connection.results.first() }
            connection.run(ServerAction.CheckForUpdates)
            withTimeout(10_000) { result.await() }
        }
        assertEquals(ActionResult(ServerAction.CheckForUpdates, null, updates = 1), check())
        assertEquals(1, unraid.operations.count { it == "CheckForUpdates" })
        assertTrue(web.changes.isEmpty())

        // Unraids Webserver gibt nach einer Minute auf, der Server sucht weiter. Dann nicht noch einmal anstoßen.
        unraid.answers["CheckForUpdates"] = { MockResponse.Builder().code(504).build() }
        assertTrue(check().failure is ApiFailure.StillSearching)

        // Eine API ohne diese Suche: ohne Anmeldung ein klarer Fehler, sonst über die Weboberfläche.
        unraid.answers["CheckForUpdates"] = { FakeUnraid.error("Cannot query field", "GRAPHQL_VALIDATION_FAILED") }
        assertTrue(check().failure is ApiFailure.Unsupported)
        assertTrue(web.changes.isEmpty())
        connection.web.signIn(web.password, remember = false)
        assertEquals(1, check().updates)
        assertEquals("/plugins/dynamix.docker.manager/include/DockerUpdate.php", web.changes.single().first)
        api.close()
    }
}
