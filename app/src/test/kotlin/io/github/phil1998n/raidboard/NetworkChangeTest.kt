// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.background.BackgroundAccess
import io.github.phil1998n.raidboard.background.HomeNetwork
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.net.NetworkGeneration
import io.github.phil1998n.raidboard.data.net.ServerHttpClient
import io.github.phil1998n.raidboard.data.web.ServerGate
import io.github.phil1998n.raidboard.data.web.WebSession
import io.github.phil1998n.raidboard.domain.*
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.RecordedRequest
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowNetworkCapabilities

/** Über http gilt alles Geprüfte nur in dem Netz, in dem es geprüft wurde. */
@RunWith(AndroidJUnit4::class)
class NetworkChangeTest {
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val unraid = FakeUnraid().apply { server.start() }
    private val home = unraid.server.dispatcher
    private val server = Server("s", "Tower", ServerAddress(unraid.url), apiKey = "secret-key")
    private val api = GraphQlUnraidApi(server, { network })
    private val session = WebSession(api::http, connectTo = api::httpAt)
    @Volatile private var network = 0
    /** Was das fremde Gerät im neuen Netz zu sehen bekam. */
    private val seen = CopyOnWriteArrayList<String>()

    @After fun stop() {
        api.close()
        unraid.close()
    }

    private suspend fun signIn() = session.signIn("rootpass", remember = false, allowUnencrypted = UnencryptedConsent(server.local, network))

    /** Ab jetzt antwortet unter derselben Adresse ein anderes Gerät, vielleicht selbst ein Unraid. */
    private fun changeNetwork(toUnraid: Boolean) {
        unraid.server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                seen += listOfNotNull(request.url.encodedPath, request.headers["Cookie"], request.headers["x-api-key"]).joinToString(" ")
                if (!toUnraid) return MockResponse.Builder().code(404).build()
                if (request.url.encodedPath == "/graphql") return FakeUnraid.data("""{"__typename":"Query","me":{"id":"u","name":"k","roles":["VIEWER"],"permissions":[]}}""")
                return MockResponse.Builder().body("csrf_token = \"ABCDEF0123456789\"").build()
            }
        }
        network++
    }

    private fun assertNoSecrets(vararg secrets: String) = assertTrue("$seen", seen.none { line -> secrets.any { it in line } })

    private suspend fun failure(work: suspend () -> Unit) = runCatching { work() }.exceptionOrNull()

    @Test fun theRootSessionStaysInItsNetwork() = runBlocking {
        signIn()
        session.reboot()
        changeNetwork(toUnraid = true)
        assertTrue(failure { session.reboot() } is ApiFailure.SignInRequired)
        assertTrue(failure { session.browserSession() } is ApiFailure.SignInRequired)
        assertTrue(failure { session.containerStats().first() } is ApiFailure.SignInRequired)
        assertTrue(seen.isNotEmpty())
        assertNoSecrets("unraid_test")
    }

    @Test fun anActionEndsWhenTheNetworkChangesBeforeItIsSent() = runBlocking {
        signIn()
        listOf(true, false).forEach { toUnraid ->
            seen.clear()
            unraid.server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest) = home.dispatch(request).also { if (request.url.encodedPath == "/Tools") changeNetwork(toUnraid) }
            }
            assertTrue(failure { session.reboot() } is ApiFailure.Unreachable)
            assertEquals(emptyList<String>(), seen.toList())
            unraid.server.dispatcher = home
            signIn()
        }
        assertTrue(unraid.web.changes.isEmpty())
    }

    @Test fun theKeyIsNotSentWhenTheNetworkChangesAfterTheCheck() = runBlocking {
        unraid.server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest) = home.dispatch(request).also { if (request.headers["x-api-key"] == null) changeNetwork(toUnraid = true) }
        }
        // Eine Verbindung aus dem alten Netz führt nie ins neue.
        assertTrue(failure { api.system() } is ApiFailure.Unreachable)
        assertNoSecrets("secret-key")
    }

    @Test fun consentToSendThePasswordEndsWithTheNetwork() = runBlocking {
        val shown = session.address()
        network++
        assertTrue(failure { session.signIn("rootpass", remember = false, allowUnencrypted = shown) } is ApiFailure.PasswordUnencrypted)
        assertTrue(unraid.web.signIns.isEmpty())
        session.signIn("rootpass", remember = false, allowUnencrypted = session.address())
    }

    @Test fun signingOutEndsTheSessionsAtEveryAddress() = FakeUnraid().use { remote ->
        remote.server.start()
        runBlocking {
            val both = GraphQlUnraidApi(server.copy(remote = ServerAddress(remote.url)))
            val session = WebSession(both::http, connectTo = both::httpAt)
            session.signIn("rootpass", remember = false, allowUnencrypted = session.address())
            unraid.answers["Me"] = { MockResponse.Builder().code(404).build() }
            unraid.answers["System"] = { MockResponse.Builder().code(404).build() }
            both.system()
            session.signIn("rootpass", remember = false, allowUnencrypted = session.address())
            assertTrue(unraid.web.session != null && remote.web.session != null)
            session.signOut()
            assertNull(unraid.web.session)
            assertNull(remote.web.session)
            both.close()
        }
    }

    @Test fun aBackgroundRequestEndsWithItsNetwork() = runBlocking {
        val access = BackgroundAccess(HomeNetwork(context.getSystemService(ConnectivityManager::class.java))) { network }
        val answer = access.ask(server, "salt", { true }, httpAllowed = false, httpNetwork = null) {
            it.alerts()
            changeNetwork(toUnraid = true)
            it.alerts()
        }
        assertTrue(answer!!.result.exceptionOrNull() is ApiFailure.Unreachable)
        // Auch wenn das Netz schon vor der ersten Anfrage wechselt.
        access.ask(server, "salt", { true.also { network++ } }, httpAllowed = false, httpNetwork = null) { it.alerts() }
        assertNoSecrets("secret-key")
    }

    @Test fun everyNetworkCountsEvenBeforeAndroidReportsIt() {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        val generation = NetworkGeneration()
        generation.watch(connectivity)
        val first = generation.current()
        assertEquals("ohne Wechsel bleibt es dabei", first, generation.current())
        // Das WLAN unter einem VPN ist nicht das aktive Netz.
        @Suppress("DEPRECATION")
        val below = connectivity.allNetworks.first { it != connectivity.activeNetwork }
        shadowOf(connectivity).setNetworkCapabilities(below, null)
        val without = generation.current()
        shadowOf(connectivity).setNetworkCapabilities(below, ShadowNetworkCapabilities.newInstance().also { shadowOf(it).addTransportType(NetworkCapabilities.TRANSPORT_WIFI) })
        val second = generation.current()
        assertTrue(second > without)
        @Suppress("DEPRECATION")
        shadowOf(connectivity).setActiveNetworkInfo(connectivity.getNetworkInfo(ConnectivityManager.TYPE_WIFI))
        assertTrue(generation.current() > second)
        assertEquals(generation.current(), generation.changes.value)
    }

    private fun browser(gate: ServerGate) = OkHttpClient.Builder().proxy(Proxy(Proxy.Type.HTTP, InetSocketAddress("127.0.0.1", gate.port)))
        .followRedirects(false).retryOnConnectionFailure(false).readTimeout(5, TimeUnit.SECONDS).build()

    @Test fun theWebInterfaceReachesOnlyItsServerAndOnlyInItsNetwork() = runBlocking {
        signIn()
        val opened = session.browserSession()
        ServerGate(unraid.server.hostName, unraid.server.port, encrypted = false, opened.connect).use { gate ->
            val browser = browser(gate)
            fun load(url: String, body: String? = null) = browser.newCall(
                Request.Builder().url(url).header("Cookie", opened.cookie).header("User-Agent", "Mozilla").apply { body?.let { post(it.toRequestBody()) } }.build(),
            ).execute().use { it.code to it.body.string() }
            repeat(3) { assertTrue("Dashboard" in load("${unraid.url}/Dashboard?a=1").second) }
            assertEquals(3, unraid.web.pagesInWebView.size)
            assertEquals(200, load("${unraid.url}/update.htm", "cmdStartMover=Move&csrf_token=${unraid.web.token}").first)
            assertEquals("/update.htm" to mapOf("cmdStartMover" to "Move"), unraid.web.changes.single())
            assertThrows(IOException::class.java) { load("http://andere.example/") }
            FakeUnraid().use { container ->
                container.server.start()
                assertThrows(IOException::class.java) { load("${container.url}/") }
                assertEquals("anderer Dienst auf demselben Server", 0, container.server.requestCount)
            }
            changeNetwork(toUnraid = true)
            val late = runCatching { load("${unraid.url}/Dashboard") }
            assertTrue("$late $seen", late.exceptionOrNull() is IOException)
            assertEquals(emptyList<String>(), seen.toList())
        }
    }

    /** So öffnet die Webansicht das Terminal und die laufenden Werte. */
    @Test fun webSocketsTunnelThroughTheSameChecks() = runBlocking {
        signIn()
        val opened = session.browserSession()
        ServerGate(unraid.server.hostName, unraid.server.port, encrypted = false, opened.connect).use { gate ->
            fun tunnel(target: String) = Socket("127.0.0.1", gate.port).use { socket ->
                socket.soTimeout = 5_000
                socket.getOutputStream().write("CONNECT $target HTTP/1.1\r\nHost: $target\r\n\r\n".toByteArray())
                val reader = socket.getInputStream().bufferedReader()
                if (reader.readLine() != "HTTP/1.1 200 OK") return@use null
                reader.readLine()
                socket.getOutputStream().write("GET /Main HTTP/1.1\r\nHost: $target\r\nCookie: ${opened.cookie}\r\nConnection: close\r\n\r\n".toByteArray())
                reader.readLine()
            }
            val target = "${unraid.server.hostName}:${unraid.server.port}"
            assertEquals("HTTP/1.1 200 OK", tunnel(target))
            assertNull(tunnel("andere.example:80"))
            assertNull(tunnel("${unraid.server.hostName}:22"))
            assertNull(tunnel(unraid.server.hostName))
            network++
            assertNull(tunnel(target))
        }
    }

    @Test fun withHttpsOnlyTunnelsToTheServerPassThrough() = FakeUnraid().use { other ->
        other.server.start()
        val certificate = HeldCertificate.Builder().commonName("tower.local").addSubjectAlternativeName("localhost").build()
        unraid.web.session = "s1"
        val own = TlsFront(unraid.server.port, certificate)
        val url = own.url.toHttpUrl()
        ServerGate(url.host, url.port, encrypted = true, ServerHttpClient(ServerAddress(own.url))::connect).use { gate ->
            val trusted = HandshakeCertificates.Builder().addTrustedCertificate(certificate.certificate).build()
            val browser = browser(gate).newBuilder().sslSocketFactory(trusted.sslSocketFactory(), trusted.trustManager).build()
            fun load(url: String) = browser.newCall(Request.Builder().url(url).header("Cookie", "unraid_test=s1").build()).execute().use { it.body.string() }
            assertTrue("Dashboard" in load("${own.url}/Dashboard"))
            TlsFront(other.server.port, certificate).use { front -> assertThrows(IOException::class.java) { load("${front.url}/") } }
            assertThrows(IOException::class.java) { load("http://${url.host}:${url.port}/") }
            assertEquals(0, other.server.requestCount)
        }
        own.close()
    }

    @Test fun publicAddressesAreRefusedForTheWebInterface() {
        val http = ServerHttpClient(ServerAddress("http://8.8.8.8"))
        assertThrows(io.github.phil1998n.raidboard.data.net.PublicAddressException::class.java) { http.connect() }
    }
}
