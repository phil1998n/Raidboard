// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.lifecycle.viewModelScope
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.data.store.LastSeen
import io.github.phil1998n.raidboard.data.store.Part
import io.github.phil1998n.raidboard.data.store.SecretCipher
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.Share
import io.github.phil1998n.raidboard.ui.state.OverviewUiState
import io.github.phil1998n.raidboard.ui.state.ServerViewModel
import java.io.File
import java.time.Instant
import java.util.concurrent.CountDownLatch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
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

/** Beim Öffnen stehen sofort die letzten Werte da. Sie sind als alt erkennbar und lösen nichts aus. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class LastSeenTest {
    @get:Rule val folder = TemporaryFolder()
    private val unraid = FakeUnraid()
    private val models = mutableListOf<ServerViewModel>()
    private val file get() = File(folder.root, "last-seen")
    private var held = CountDownLatch(0)

    @Before fun start() {
        Dispatchers.setMain(Dispatchers.Unconfined)
        unraid.roles = """["ADMIN"]"""
        unraid.server.start()
    }

    @After fun stop() {
        held.countDown()
        runBlocking { models.forEach { it.viewModelScope.coroutineContext.job.cancelAndJoin() } }
        unraid.close()
        Dispatchers.resetMain()
    }

    /** Hält alle Antworten zurück, bis [held] freigegeben wird. */
    private fun holdAnswers() {
        val latch = CountDownLatch(1).also { held = it }
        for (name in listOf("System", "Array", "Containers", "VirtualMachines", "Me")) unraid.answers[name] = {
            latch.await()
            // Danach gilt wieder die normale Antwort, die nächste Abfrage kommt gleich.
            unraid.answers.remove(name)
            FakeUnraid.error("gleich", "INTERNAL_SERVER_ERROR")
        }
    }

    private suspend fun startApp(now: () -> Instant = Instant::now): Pair<AppContainer, ServerViewModel> {
        val container = AppContainer(folder.root, ReversingCipher)
        withTimeout(15_000) { container.store.data.first { it != null } }
        return container to ServerViewModel(container, now).also { models += it }
    }

    private suspend fun ServerViewModel.fresh(): OverviewUiState = withTimeout(15_000) {
        overview.first { it.storage.data != null && it.containers.data != null && it.system.data != null && it.access.canControl(ServerAction.StopArray.area) && it.access.isReady }
    }

    /** Einmal benutzt und verlassen. */
    private suspend fun useAndLeave() {
        val container = AppContainer(folder.root, ReversingCipher)
        container.store.saveServer(Server("1", "Eins", ServerAddress(unraid.url), apiKey = "secret-key"), activate = true)
        val model = ServerViewModel(container).also { models += it }
        model.fresh()
        container.saveLastSeen()
    }

    @Test fun aRestartShowsTheLastValuesAtOnceButLocksActions() = runBlocking {
        useAndLeave()
        holdAnswers()
        val (_, model) = startApp()
        // Schon der allererste Zustand, noch bevor jemand zuhört.
        val first = model.overview.value
        assertEquals("STARTED", first.storage.data?.rawState)
        assertEquals(2, first.containers.data?.size)
        assertNotNull(first.storage.updatingSince)
        assertTrue(first.access.canControl(ServerAction.StopArray.area))
        assertFalse(first.access.isReady)

        val watching = launch(Dispatchers.Default) { model.overview.collect {} }
        withTimeout(15_000) { model.overview.first { it.storage.refreshing } }
        model.request(ServerAction.StopArray)
        assertNull("alte Werte lösen nichts aus", model.confirmation.value)

        held.countDown()
        withTimeout(15_000) { model.overview.first { it.storage.failure != null } }
        model.request(ServerAction.StopArray)
        assertNull(model.confirmation.value)
        while (!model.overview.value.access.isReady) { model.refresh(); delay(50) }
        model.request(ServerAction.StopArray)
        assertNotNull("mit frischen Werten geht es wieder", model.confirmation.value)
        watching.cancel()
    }

    @Test fun anUnreachableServerKeepsOldValuesMarkedAsOld() = runBlocking {
        useAndLeave()
        unraid.close()
        val (_, model) = startApp()
        val state = withTimeout(30_000) { model.overview.first { it.storage.failure != null } }
        assertTrue(state.storage.isStale)
        assertNotNull(state.storage.data)
        assertNotNull(state.storage.updatedAt)
        assertFalse(state.access.isReady)
    }

    /** Android hat die App angehalten, bevor die Abfragen endeten. */
    @Test fun returningToAPausedAppMarksTheValuesAndTheQuestionWaits() = returnAfterAnHour(pollingEnded = false)

    @Test fun returningAfterThePollingEndedMarksTheValuesAndTheQuestionWaits() = returnAfterAnHour(pollingEnded = true)

    private fun returnAfterAnHour(pollingEnded: Boolean) = runBlocking {
        val time = MutableStateFlow(Instant.now())
        useAndLeave()
        val (_, model) = startApp(time::value)
        val watching = launch(Dispatchers.Default) { model.overview.collect {} }
        model.fresh()
        model.request(ServerAction.StopArray)
        withTimeout(15_000) { model.confirmation.first { it?.checking == false } }
        watching.cancelAndJoin()
        // Die Seite und darunter ihre Werte warten nacheinander je fünf Sekunden, bevor sie aufhören.
        if (pollingEnded) delay(10_500)
        time.value = time.value.plusSeconds(3600)
        holdAnswers()
        val back = launch(Dispatchers.Default) { model.overview.collect {} }
        model.refresh()
        val state = withTimeout(15_000) { model.overview.first { it.storage.outdated } }
        assertNotNull(state.storage.data)
        assertFalse(withTimeout(15_000) { model.canConfirm.first { !it } })
        model.confirm()
        delay(200)
        assertEquals("STARTED", unraid.arrayState)
        assertFalse("SetArrayState" in unraid.operations)
        back.cancel()
    }

    @Test fun theFileIsEncryptedAndHoldsNoLogsOrMessages() = runBlocking {
        useAndLeave()
        val content = file.readText()
        assertTrue(content.startsWith("x"))
        assertFalse("nur verschlüsselt", "media" in content || "Alpha" in content || "disk1" in content)
        val plain = ReversingCipher.decrypt(content)
        assertTrue("Alpha" in plain)
        assertFalse("keine Schlüssel oder Adressen", "secret-key" in plain || unraid.url in plain)
    }

    @Test fun removingAServerDeletesItsValues() = runBlocking {
        useAndLeave()
        val (container, _) = startApp()
        assertTrue(file.exists())
        container.removeServer("1")
        assertFalse(file.exists())
        assertNull(container.lastSeen.section("1", Part.STORAGE).data)
    }

    @Test fun aFailedSaveLeavesNoRemovedServerBehind() = runBlocking {
        var broken = false
        val cipher = object : SecretCipher {
            override fun encrypt(plain: String) = if (broken) error("Keystore") else ReversingCipher.encrypt(plain)
            override fun decrypt(encrypted: String) = ReversingCipher.decrypt(encrypted)
        }
        val seen = LastSeen(file, cipher).apply { load() }
        for (id in listOf("1", "2")) seen.keep(id, Part.SHARES, Section(emptyList<Share>(), Instant.now()))
        seen.save(setOf("1", "2"))
        assertTrue(file.exists())
        broken = true
        seen.save(setOf("2"))
        assertFalse(file.exists())
    }

    @Test fun theDemoIsNeverSavedAndABrokenFileIsIgnored() = runBlocking {
        file.writeText("kaputt")
        val seen = LastSeen(file, ReversingCipher).apply { load() }
        assertNull(seen.section("1", Part.SHARES).data)
        val shares = Section(emptyList<Share>(), Instant.now())
        seen.keep(Server.DEMO_ID, Part.SHARES, shares)
        seen.save(emptySet())
        assertFalse(file.exists())
        // Was der Server nicht bestätigt hat, ersetzt nichts.
        seen.keep("1", Part.SHARES, shares.copy(failure = ApiFailure.Timeout()))
        assertNull(seen.section("1", Part.SHARES).data)
    }

    @Test fun anUnknownUpsSurvivesTheRestart() = runBlocking {
        val at = Instant.parse("2026-12-23T16:05:00Z")
        LastSeen(file, ReversingCipher).run { load(); keep("1", Part.UPS, Section(null, at)); save(setOf("1")) }
        val read = LastSeen(file, ReversingCipher).apply { load() }.section("1", Part.UPS)
        assertEquals(Section(null, at, outdated = true), read)
    }
}
