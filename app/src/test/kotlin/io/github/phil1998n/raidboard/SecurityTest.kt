// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.lifecycle.viewModelScope
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.auth.AuthorizationFlow
import io.github.phil1998n.raidboard.data.net.PrivateOnlyDns
import io.github.phil1998n.raidboard.data.net.PublicAddressException
import io.github.phil1998n.raidboard.data.net.isPrivate
import io.github.phil1998n.raidboard.data.store.AppStore
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.ui.state.AddServerUiState
import io.github.phil1998n.raidboard.ui.state.AddServerViewModel
import io.github.phil1998n.raidboard.ui.state.ServerViewModel
import java.net.InetAddress
import java.net.ServerSocket
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import mockwebserver3.MockResponse
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.After
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith

/** Angriffe und Fehlbedienungen, gegen die die App geschützt sein muss. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class SecurityTest {
    @get:Rule val folder = TemporaryFolder()
    private val home = FakeUnraid()
    private val other = FakeUnraid()

    @Before fun start() {
        Dispatchers.setMain(Dispatchers.Unconfined)
        home.server.start()
        other.server.start()
    }

    @After fun stop() {
        home.close()
        other.close()
        Dispatchers.resetMain()
    }

    private suspend fun containerWith(vararg servers: Server) = AppContainer(folder.root, ReversingCipher).also { container ->
        servers.forEachIndexed { index, server -> container.store.saveServer(server, activate = index == 0) }
    }

    private fun server(id: String, url: String) = Server(id, "Server $id", ServerAddress(url), apiKey = "secret-key")

    @Test fun aConfirmationNeverReachesAnotherServer() = runBlocking {
        home.roles = """["ADMIN"]"""
        other.roles = """["ADMIN"]"""
        val container = containerWith(server("1", home.url), server("2", other.url))
        val model = ServerViewModel(container)
        val watching = launch(Dispatchers.Default) { model.access.collect {} }
        withTimeout(15_000) { model.access.first { it.permissions.data != null } }
        model.request(ServerAction.StopArray)
        withTimeout(15_000) { model.confirmation.first { it?.checking == false } }
        container.store.activate("2")
        withTimeout(15_000) { container.connection.first { it?.server?.id == "2" }!!.permissions.first { it != null } }
        model.confirm()
        delay(1_500)
        assertEquals("die Rückfrage galt Server 1", "STARTED", other.arrayState)
        watching.cancel()
        model.viewModelScope.coroutineContext.job.cancelAndJoin()
    }

    @Test fun anUnencryptedRemoteAddressNeedsConsentBeforeTheKeyIsSent() = runBlocking {
        val container = containerWith(server("1", home.url))
        val model = AddServerViewModel(container, extendServerId = "1", browserDoneText = "")
        model.setAddress(other.url)
        model.checkAddress()
        delay(2_000)
        assertTrue("gesendete Schlüssel: ${other.keysSeen}", other.keysSeen.all { it == null })
        model.viewModelScope.coroutineContext.job.cancelAndJoin()
    }

    @Test fun aForeignDeviceAtTheHttpAddressNeverSeesTheKey() = runBlocking {
        listOf("Me", "System", "Identity", "Probe").forEach { name ->
            other.answers[name] = { MockResponse.Builder().body("<html>Drucker</html>").build() }
        }
        val api = GraphQlUnraidApi(server("1", other.url))
        runCatching { api.system() }
        api.close()
        assertTrue("gesendete Schlüssel: ${other.keysSeen}", other.keysSeen.all { it == null })
    }

    @Test fun aDamagedFileDoesNotStopTheApp() = runBlocking {
        val file = folder.newFile().apply { writeText("{\"servers\":[") }
        val store = AppStore(file, ReversingCipher)
        store.load()
        assertEquals(emptyList<Server>(), store.data.value!!.servers)
    }

    @Test fun anotherAppCannotTakeTheLocalhostPort() = AuthorizationFlow("").use { flow ->
        assumeTrue("ohne IPv6 nicht prüfbar", runCatching { ServerSocket(0, 1, InetAddress.getByName("::1")).close() }.isSuccess)
        val port = flow.authorizationUrl("https://tower", false).toHttpUrl().queryParameter("redirect_uri")!!.toHttpUrl().port
        val taken = runCatching { ServerSocket(port, 1, InetAddress.getByName("::1")).close() }.isFailure
        assertTrue("[::1]:$port ist frei, localhost kann dorthin zeigen", taken)
    }

    @Test fun afterConsentTheRemoteAddressIsChecked() = runBlocking {
        val container = containerWith(server("1", home.url))
        val model = AddServerViewModel(container, extendServerId = "1", browserDoneText = "")
        model.setAddress(other.url)
        model.checkAddress()
        withTimeout(15_000) { model.uiState.first { it.step is AddServerUiState.Step.Unencrypted } }
        model.acceptUnencrypted()
        withTimeout(15_000) { model.uiState.first { it.finished } }
        assertEquals(other.url, container.store.data.value!!.servers.single().remote?.url)
        model.viewModelScope.coroutineContext.job.cancelAndJoin()
    }

    @Test fun aNetworkChangeForcesANewCheckBeforeTheKey() = runBlocking {
        var generation = 0
        val api = GraphQlUnraidApi(server("1", other.url), { generation })
        api.system()
        val sent = other.keysSeen.count { it != null }
        listOf("System", "Probe").forEach { name ->
            other.answers[name] = { MockResponse.Builder().body("<html>Drucker</html>").build() }
        }
        generation++
        assertTrue(runCatching { api.system() }.exceptionOrNull() is ApiFailure.NotUnraid)
        assertEquals("nach dem Netzwechsel ging kein Schlüssel mehr raus", sent, other.keysSeen.count { it != null })
        api.close()
    }

    @Test fun onlyPrivateAddressesMayUseHttp() {
        fun private(text: String) = InetAddress.getByName(text).isPrivate()
        listOf("127.0.0.1", "10.1.2.3", "172.16.0.1", "192.168.1.10", "169.254.1.1", "100.64.0.1", "100.127.255.1", "::1", "fd00::1", "fe80::1")
            .forEach { assertTrue(it, private(it)) }
        listOf("8.8.8.8", "172.32.0.1", "100.63.0.1", "100.128.0.1", "2001:db8::1").forEach { assertFalse(it, private(it)) }
        val split = PrivateOnlyDns { listOf(InetAddress.getByName("8.8.8.8"), InetAddress.getByName("192.168.1.10")) }
        assertEquals(listOf("192.168.1.10"), split.lookup("tower.example.org").map { it.hostAddress })
        val public = PrivateOnlyDns { listOf(InetAddress.getByName("8.8.8.8")) }
        assertTrue(runCatching { public.lookup("tower.example.org") }.exceptionOrNull() is PublicAddressException)
    }

    @Test fun aDamagedFileIsKeptAside() = runBlocking {
        val file = folder.newFile().apply { writeText("kaputt") }
        val store = AppStore(file, ReversingCipher).also { it.load() }
        store.saveServer(server("1", "https://a"))
        assertEquals("kaputt", java.io.File(file.path + ".damaged").readText())
        assertEquals(1, AppStore(file, ReversingCipher).also { it.load() }.data.value!!.servers.size)
        store.removeServer("1")
        assertFalse("mit dem Server verschwindet auch die Kopie", java.io.File(file.path + ".damaged").exists())
    }
}
