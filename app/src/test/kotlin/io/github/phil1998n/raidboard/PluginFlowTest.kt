// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.net.FoundServer
import io.github.phil1998n.raidboard.data.net.ServerFinder
import io.github.phil1998n.raidboard.domain.Plan
import io.github.phil1998n.raidboard.domain.PlanAction
import io.github.phil1998n.raidboard.domain.Schedule
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.ui.navigation.Platform
import io.github.phil1998n.raidboard.ui.navigation.RaidboardApp
import io.github.phil1998n.raidboard.ui.screens.plugin.PlanActions
import io.github.phil1998n.raidboard.ui.screens.plugin.PlansScreen
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** Bedient die Seiten, die es nur mit dem Plugin gibt. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "de-w411dp-h2400dp")
class PluginFlowTest {
    @get:Rule val folder = TemporaryFolder()
    @get:Rule val compose = createComposeRule()
    private val container by lazy { AppContainer(folder.root, ReversingCipher) }

    private object NoPlatform : Platform {
        override val language = AppLanguage.SYSTEM
        override fun setLanguage(language: AppLanguage) = Unit
        override val lockAvailable = true
        override fun openWebPage(url: String, private: Boolean) = true
        override fun protectScreen(protect: Boolean) = Unit
        override fun returnToApp() = Unit
        override fun confirmLockChange(onConfirmed: () -> Unit) = onConfirmed()
        override val ownerConfirmed = true
        override fun confirmOwner(onConfirmed: () -> Unit) = onConfirmed()
    }

    private fun open(viewOnly: Boolean = false) {
        runBlocking {
            container.store.activate(Server.DEMO_ID)
            container.store.setViewOnly(viewOnly)
        }
        compose.setContent { RaidboardTheme { RaidboardApp(container, NoPlatform) } }
        waitFor("Demo-Tower")
    }

    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)

    private fun tap(text: String) {
        waitFor(text)
        compose.onAllNodes(hasText(text) and hasClickAction()).onLast().performScrollTo().performClick()
    }

    private fun openPlans() {
        compose.onNodeWithContentDescription("Einstellungen").performClick()
        tap("Raidboard-Plugin")
        waitFor("Plugin läuft")
        // Denselben Namen trägt weiter unten der Schalter.
        compose.onNode(hasText("Geplante Aktionen") and hasClickAction() and !isToggleable()).performClick()
        waitFor("Das Plugin führt diese Aktionen aus")
    }

    @Test fun plansAreMadeSkippedAndRemoved() {
        open()
        openPlans()
        tap("Aktion planen")
        waitFor("Jede Woche")
        compose.onNode(hasText("Speichern") and hasClickAction()).assertIsNotEnabled()
        tap("jellyfin")
        tap("Einmalig")
        tap("Morgen")
        tap("Speichern")
        waitFor("jellyfin neu starten")
        waitFor("Einmalig: Morgen, 04:00")
        compose.onAllNodes(hasText("Nächstes Mal auslassen") and hasClickAction()).onFirst().performClick()
        waitFor("Fällt aus: ")
        compose.onAllNodes(hasText("Entfernen") and hasClickAction()).onLast().performClick()
        waitFor("Diese Aktion entfernen?")
        waitFor("Server herunterfahren, ")
        compose.onAllNodes(hasText("Entfernen") and hasClickAction()).onLast().performClick()
        compose.waitUntilDoesNotExist(hasText("Server herunterfahren"), 10_000)
    }

    /** Tag und Uhrzeit bleiben auch bei vielen Containern in der Nähe. */
    @Test fun aLongContainerListShrinksAfterTheChoice() {
        val names = (1..20).map { "container-$it" }
        val saved = mutableListOf<Plan>()
        compose.setContent { RaidboardTheme { PlansScreen(Schedule(ZoneId.of("Europe/Berlin"), emptyList()), names, false, null, PlanActions(saved::add, {}, { _, _ -> }, { _, _ -> }, {})) } }
        tap("Aktion planen")
        tap("container-7")
        compose.onNodeWithText("container-8").assertDoesNotExist()
        compose.onNodeWithText("container-7").assertIsSelected()
        tap("Anderen wählen")
        tap("container-20")
        compose.onNodeWithText("container-7").assertDoesNotExist()
        tap("Speichern")
        compose.waitUntil(10_000) { saved.isNotEmpty() }
        assertEquals("container-20", saved.single().target)
    }

    /** Eine abgeschaltete Aktion darf durch das Ändern nicht unbemerkt wieder laufen. */
    @Test fun changingAPlanKeepsItSwitchedOff() {
        val weekly = Plan("00000000000000a1", PlanAction.SHUT_DOWN, "", LocalTime.of(1, 0), setOf(DayOfWeek.MONDAY), enabled = false)
        val over = Plan("00000000000000a2", PlanAction.STOP, "web", LocalTime.of(1, 0), date = LocalDate.of(2026, 1, 2), enabled = false)
        val ahead = over.copy(id = "00000000000000a3", target = "db", date = LocalDate.now().plusDays(5))
        val saved = mutableListOf<Plan>()
        compose.setContent {
            RaidboardTheme { PlansScreen(Schedule(ZoneId.systemDefault(), listOf(weekly, over, ahead)), listOf("web", "db"), false, null, PlanActions(saved::add, {}, { _, _ -> }, { _, _ -> }, {})) }
        }
        repeat(3) { index ->
            compose.onAllNodes(hasText("Ändern") and hasClickAction())[index].performScrollTo().performClick()
            tap("Speichern")
            compose.waitUntil(10_000) { saved.size == index + 1 }
            compose.waitForIdle()
        }
        assertEquals(mapOf(weekly.id to false, over.id to true, ahead.id to false), saved.associate { it.id to it.enabled })
        // Ein abgeschalteter Termin, der noch kommt, lässt sich auch ohne Ändern wieder einschalten.
        compose.onAllNodes(isToggleable()).apply {
            get(0).assertIsEnabled()
            get(1).assertIsNotEnabled()
            get(2).assertIsEnabled()
        }
    }

    @Test fun viewOnlyShowsPlansWithoutButtons() {
        open(viewOnly = true)
        openPlans()
        waitFor("minecraft stoppen")
        listOf("Aktion planen", "Entfernen", "Ändern", "Nächstes Mal auslassen").forEach { compose.onNodeWithText(it).assertDoesNotExist() }
        compose.onAllNodes(isToggleable()).assertAll(isNotEnabled())
    }

    @Test fun theProcessorCardOpensTheHistory() {
        open()
        waitFor("Lüfter")
        compose.onAllNodes(hasText("CPU") and hasClickAction()).onFirst().performClick()
        waitFor("Plattentemperatur")
        tap("Disk 3")
        tap("8 Wochen")
        waitFor("Tiefster")
    }

    @Test fun aServerWithoutThePluginLooksAsBefore() {
        val unraid = FakeUnraid().apply { server.start() }
        unraid.use {
            // Reste eines entfernten Plugins zählen nicht.
            unraid.logFiles["raidboard.json"] = PluginTest.status(Instant.now().epochSecond)
            runBlocking { container.store.saveServer(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"), activate = true) }
            compose.setContent { RaidboardTheme { RaidboardApp(container, NoPlatform) } }
            waitFor("1 von 2 l")
            compose.waitUntil(10_000) { "Plugins" in unraid.operations }
            compose.waitForIdle()
            compose.onNodeWithText("it8686 1").assertDoesNotExist()
            compose.onAllNodes(hasText("CPU") and hasClickAction()).assertCountEquals(0)
            assertTrue("LastLogLine" !in unraid.operations)
        }
    }

    @Test fun aFoundServerIsOnlyASuggestion() {
        var stopped = false
        container.finder = ServerFinder { flowOf(listOf(FoundServer("Tower", "http://192.168.1.10"))).onCompletion { stopped = true } }
        compose.setContent { RaidboardTheme { RaidboardApp(container, NoPlatform) } }
        tap("Server verbinden")
        waitFor("In deinem Netz gefunden")
        waitFor("http://192.168.1.10")
        assertTrue("nichts wird von selbst verbunden", container.store.data.value!!.servers.isEmpty())
        assertTrue(stopped)
    }
}
