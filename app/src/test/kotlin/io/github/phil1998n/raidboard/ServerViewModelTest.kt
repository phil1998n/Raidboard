// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.lifecycle.viewModelScope
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.ui.state.ServerViewModel
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class ServerViewModelTest {
    @get:Rule val folder = TemporaryFolder()
    private val first = FakeUnraid()
    private val second = FakeUnraid()
    private var model: ServerViewModel? = null
    private lateinit var container: AppContainer

    @Before fun start() {
        Dispatchers.setMain(Dispatchers.Unconfined)
        first.server.start()
        second.server.start()
    }

    @After fun stop() {
        // Erst alles beenden, was noch auf Dispatchers.Main läuft.
        runBlocking { model?.viewModelScope?.coroutineContext?.job?.cancelAndJoin() }
        first.close()
        second.close()
        Dispatchers.resetMain()
    }

    private suspend fun viewModel(): ServerViewModel {
        container = AppContainer(folder.root, ReversingCipher)
        container.store.saveServer(Server("1", "Eins", ServerAddress(first.url), apiKey = "secret-key"), activate = true)
        container.store.saveServer(Server("2", "Zwei", ServerAddress(second.url), apiKey = "secret-key"))
        return ServerViewModel(container).also { model = it }
    }

    @Test fun summarisesAllServersAndKeepsFailuresApart() = runBlocking {
        second.answers["Array"] = { FakeUnraid.error("kaputt", "INTERNAL_SERVER_ERROR") }
        val model = viewModel()
        val summaries = withTimeout(15_000) {
            model.servers.first { all -> all.size == 2 && all.all { !it.system.isLoading && !it.storage.isLoading } }
        }
        assertEquals(listOf("Eins" to true, "Zwei" to false), summaries.map { it.name to it.active })
        assertNotNull(summaries[0].storage.data)
        assertTrue(summaries[1].storage.failure is ApiFailure.ServerError)
        assertNotNull(summaries[1].system.data)
    }

    @Test fun confirmationCountsWhatTheArrayStopEnds() = runBlocking {
        first.roles = """["ADMIN"]"""
        val model = viewModel()
        val watching = launch(Dispatchers.Default) { model.access.collect {} }
        withTimeout(15_000) { model.access.first { it.permissions.data != null } }
        model.request(ServerAction.StopArray)
        val confirmation = withTimeout(15_000) { model.confirmation.first { it?.checking == false } }!!
        assertEquals(1, confirmation.runningContainers)
        assertEquals(1, confirmation.runningVms)
        assertEquals(true, confirmation.parityActive)
        assertEquals("ohne Bestätigung passiert nichts", "STARTED", first.arrayState)
        // Erst zuhören, dann bestätigen: Ergebnisse werden nicht aufgehoben. Direkt an der Verbindung, denn über
        // model.results beginnt das Zuhören erst einen Schritt später, und eine schnelle Antwort ginge verloren.
        val results = container.connection.value!!.results
        val result = async(start = CoroutineStart.UNDISPATCHED) { withTimeout(15_000) { results.first() } }
        model.confirm()
        assertNull(result.await().failure)
        assertEquals("STOPPED", first.arrayState)
        assertEquals("STARTED", second.arrayState)
        watching.cancel()
    }
}
