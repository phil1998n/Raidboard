// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.content.Context
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.store.AppData
import io.github.phil1998n.raidboard.data.store.NavigationArea
import io.github.phil1998n.raidboard.data.store.OverviewArea
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.ui.navigation.Platform
import io.github.phil1998n.raidboard.ui.navigation.RaidboardApp
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import kotlinx.coroutines.runBlocking
import okhttp3.tls.HeldCertificate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** Bedient die ganze App im Demo-Modus. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "de-w411dp-h2400dp")
class AppFlowTest {
    @get:Rule val folder = TemporaryFolder()
    @get:Rule val compose = createComposeRule()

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

    private lateinit var container: AppContainer

    private fun open(demo: Boolean = true) {
        container = AppContainer(folder.root, ReversingCipher)
        if (demo) runBlocking { container.store.activate(Server.DEMO_ID) }
        compose.setContent { RaidboardTheme { RaidboardApp(container, NoPlatform) } }
    }

    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)

    /** Die Navigation zeigt nur den Namen des aktiven Bereichs, die anderen sind Symbole mit Beschreibung. */
    private fun openTab(name: String) {
        compose.waitUntilAtLeastOneExists(hasContentDescription(name), 10_000)
        compose.onNode(hasContentDescription(name) and hasClickAction()).performClick()
    }

    @Test fun startsWithWelcomeAndOpensTheDemo() {
        open(demo = false)
        waitFor("Erst die Demo ansehen")
        compose.onNodeWithText("Erst die Demo ansehen").performClick()
        waitFor("Demo-Tower")
        waitFor("7 von 8 laufen")
    }

    @Test fun stoppingTheArrayNamesWhatEndsAndThenStops() {
        openStopSheet()
        compose.onNodeWithText("7 Container").assertExists()
        compose.onNodeWithText("1 VM").assertExists()
        compose.onNodeWithText("Paritätsprüfung", substring = true).assertExists()
        compose.onNodeWithContentDescription(SLIDER).performTouchInput { swipeRight(startX = 40f, endX = right) }
        waitFor("Array ist gestoppt")
        waitFor("Array starten")
    }

    @Test fun touchingTheSliderWithoutSlidingDoesNotStopTheArray() {
        openStopSheet()
        compose.onNodeWithContentDescription(SLIDER).performTouchInput { click() }
        compose.onNodeWithContentDescription(SLIDER).performTouchInput { swipeRight(startX = 40f, endX = centerX) }
        compose.waitForIdle()
        compose.onNodeWithText("Abbrechen").performClick()
        compose.waitUntilDoesNotExist(hasContentDescription(SLIDER), 10_000)
        waitFor("Array läuft")
        compose.onNodeWithText("Array starten").assertDoesNotExist()
    }

    @Test fun theServerMenuStopsTheArrayAfterSliding() {
        open()
        openServerMenu()
        compose.onNodeWithText("Array stoppen").performClick()
        waitFor("werden beendet")
        compose.onNodeWithContentDescription(SLIDER).performTouchInput { swipeRight(startX = 40f, endX = right) }
        waitFor("Gestoppt")
        openServerMenu()
        compose.onNodeWithText("Array starten").assertExists()
    }

    @Test fun shuttingDownNamesTheServerAndNeedsSliding() {
        open()
        openServerMenu()
        compose.onNodeWithText("Herunterfahren").performClick()
        waitFor("Demo-Tower bleibt aus")
        waitFor("werden beendet")
        compose.onNodeWithContentDescription("Zum Ausschalten schieben").performTouchInput { click() }
        compose.waitForIdle()
        compose.onNodeWithText("Server herunterfahren?").assertExists()
    }

    @Test fun stopsSeveralContainersAtOnce() {
        open()
        openTab("Container")
        compose.waitUntilAtLeastOneExists(hasContentDescription("Mehrere auswählen"), 10_000)
        compose.onNodeWithContentDescription("Mehrere auswählen").performClick()
        compose.onNodeWithText("0 ausgewählt").assertExists()
        val names = listOf("immich", "jellyfin")
        names.forEach { compose.onNode(hasText(it) and isToggleable()).performClick() }
        waitFor("2 ausgewählt")
        compose.onNode(hasText("Stoppen") and hasClickAction()).performClick()
        waitFor("2 Container stoppen?")
        names.forEach { compose.onAllNodesWithText(it, substring = true).assertAny(hasText(it, substring = true)) }
        compose.onAllNodes(hasText("Stoppen") and hasClickAction()).onLast().performClick()
        waitFor("5 von 8 laufen")
        waitFor("Erledigt.")
    }

    @Test fun showsNetworkAndParityHistory() {
        open()
        compose.waitUntilAtLeastOneExists(hasText("Netzwerk"), 10_000)
        compose.onNode(hasText("Netzwerk") and hasClickAction()).performScrollTo().performClick()
        waitFor("Seit dem Start des Servers")
        compose.onNodeWithContentDescription("Zurück").performClick()
        openTab("Speicher")
        waitFor("Paritätsverlauf")
        compose.onNodeWithText("Paritätsverlauf").performScrollTo().performClick()
        waitFor("Abgeschlossen")
    }

    @Test fun pinsAContainerAndCountsItsSpace() {
        open()
        openTab("Container")
        waitFor("jellyfin")
        compose.onNodeWithText("Angeheftet").assertDoesNotExist()
        compose.onAllNodes(hasText("jellyfin") and hasClickAction()).onFirst().performScrollTo().performClick()
        waitFor("Anheften")
        compose.onNodeWithText("Anheften").performClick()
        waitFor("Lösen")
        compose.onNodeWithText("Speicherbedarf anzeigen").performScrollTo().performClick()
        waitFor("Eigene Daten")
        waitFor("Mit Image")
        compose.onNodeWithContentDescription("Zurück").performClick()
        waitFor("Angeheftet")
        assertEquals(setOf("jellyfin"), container.store.data.value!!.pinned[Server.DEMO_ID])
        compose.whileRunning { container.store.setPinned(Server.DEMO_ID, "jellyfin", false) }
        compose.waitUntilDoesNotExist(hasText("Angeheftet"), 10_000)
    }

    /** Der API-Schlüssel darf hier nichts ändern. Der Neustart hängt allein an der Anmeldung als root. */
    @Test fun signsInAsRootAndRestartsTheServer() = FakeUnraid().use { unraid ->
        unraid.server.start()
        container = AppContainer(folder.root, ReversingCipher)
        runBlocking { container.store.saveServer(Server("s", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"), activate = true) }
        compose.setContent { RaidboardTheme { RaidboardApp(container, NoPlatform) } }
        openServerMenu("Tower", "Verwaltungszugang einrichten")
        compose.onNodeWithText("Verwaltungszugang einrichten").performClick()
        waitFor("Unverschlüsselt anmelden")
        compose.onNode(hasSetTextAction()).performTextInput(unraid.web.password)
        compose.onNodeWithText("Unverschlüsselt anmelden").performScrollTo().performClick()
        compose.waitUntilDoesNotExist(hasText("Unverschlüsselt anmelden"), 10_000)

        openServerMenu("Tower", "Neu starten")
        compose.onNodeWithText("Neu starten").performClick()
        waitFor("Server neu starten?")
        waitFor("wird beendet")
        assertEquals(emptyList<Any>(), unraid.web.changes.toList())
        compose.onNodeWithContentDescription("Zum Neustarten schieben").performTouchInput { swipeRight(startX = 40f, endX = right) }
        compose.waitUntil(10_000) { unraid.web.changes.isNotEmpty() }
        assertEquals(listOf("/webGui/include/Boot.php" to mapOf("cmd" to "reboot")), unraid.web.changes.toList())
    }

    private fun openServerMenu(server: String = "Demo-Tower", entry: String = "Neu starten") {
        val button = hasContentDescription("$server steuern")
        compose.waitUntilAtLeastOneExists(button, 10_000)
        compose.onNode(button).performClick()
        waitFor(entry)
    }

    private fun openStopSheet() {
        open()
        openTab("Speicher")
        compose.waitUntilAtLeastOneExists(hasContentDescription("Array verwalten"), 10_000)
        compose.onNodeWithContentDescription("Array verwalten").performClick()
        waitFor("Array stoppen")
        compose.onNodeWithText("Array stoppen").performClick()
        waitFor("Array stoppen?")
        waitFor("werden beendet")
    }

    @Test fun viewOnlyHidesEveryAction() {
        open()
        compose.whileRunning { container.store.setViewOnly(true) }
        compose.waitUntilAtLeastOneExists(hasContentDescription("Demo-Tower steuern"), 10_000)
        compose.onNodeWithContentDescription("Demo-Tower steuern").performClick()
        waitFor("Nur ansehen")
        compose.onNodeWithText("Array stoppen").assertDoesNotExist()
        compose.onNodeWithText("Herunterfahren").assertDoesNotExist()
        compose.onNode(isPopup()).performKeyInput { pressKey(androidx.compose.ui.input.key.Key.Escape) }
        compose.onNodeWithContentDescription("Terminal von Demo-Tower öffnen").assertDoesNotExist()
        openTab("Speicher")
        waitFor("Nur ansehen")
        compose.onNodeWithContentDescription("Array verwalten").assertDoesNotExist()
        openTab("VMs")
        waitFor("Home Assistant")
        waitFor("Nur ansehen")
        compose.onNodeWithContentDescription("herunterfahren", substring = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("starten", substring = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("Weitere Aktionen", substring = true).assertDoesNotExist()
        openTab("Container")
        waitFor("Updates bereit")
        compose.onNodeWithText("Alle aktualisieren").assertDoesNotExist()
    }

    @Test fun hiddenVmsLeaveTheBarButStayReachable() {
        open()
        compose.waitUntilAtLeastOneExists(hasContentDescription("Einstellungen"), 10_000)
        compose.onNodeWithContentDescription("Einstellungen").performClick()
        waitFor("Untere Leiste")
        compose.onNodeWithText("Untere Leiste").performScrollTo().performClick()
        waitFor("Virtuelle Maschinen")
        compose.onNodeWithText("Virtuelle Maschinen").performClick()
        // Die Auswahl wird im Hintergrund gespeichert, die Leiste folgt ihr erst danach.
        waitForData { hiddenAreas == setOf(NavigationArea.VMS) }
        compose.onNodeWithText("Fertig").performClick()
        compose.waitUntilDoesNotExist(hasText("Virtuelle Maschinen"), 10_000)
        compose.onNodeWithContentDescription("Zurück").performClick()
        compose.waitUntilAtLeastOneExists(hasContentDescription("Speicher"), 10_000)
        compose.waitUntilDoesNotExist(hasContentDescription("VMs"), 10_000)
        // Die Demo hat VMs, deshalb führt die Karte weiter dorthin. Solange steht der Bereich auch in der Leiste.
        waitFor("1 von 2 laufen")
        compose.onNodeWithText("1 von 2 laufen").performClick()
        waitFor("Home Assistant")
        openTab("Speicher")
        compose.waitUntilAtLeastOneExists(hasText("Speicher"), 10_000)
        compose.waitUntilDoesNotExist(hasContentDescription("VMs"), 10_000)
    }

    private fun top(text: String) = compose.onNodeWithText(text).fetchSemanticsNode().boundsInRoot.top

    /** Arbeitet beim Warten ab, was auf den Hauptthread wartet. Ohne das käme das Gespeicherte hier nicht immer an. */
    private fun waitForData(condition: AppData.() -> Boolean) = compose.waitUntil(10_000) {
        compose.waitForIdle()
        container.store.data.value!!.condition()
    }

    private fun openOverviewSettings() {
        compose.waitUntilAtLeastOneExists(hasContentDescription("Einstellungen"), 10_000)
        compose.onNodeWithContentDescription("Einstellungen").performClick()
        waitFor("Bereiche umsortieren")
        compose.onNodeWithText("Bereiche umsortieren", substring = true).performScrollTo().performClick()
        waitFor("Serverbild")
    }

    private fun backToOverview() {
        compose.onNodeWithContentDescription("Zurück").performClick()
        waitFor("Untere Leiste")
        compose.onNodeWithContentDescription("Zurück").performClick()
        waitFor("Frei im Array")
    }

    @Test fun draggingReordersTheOverviewAndResetRestoresIt() {
        open()
        waitFor("Temperaturen")
        assertTrue(top("Frei im Array") < top("Temperaturen"))
        openOverviewSettings()
        val far = top("Temperaturen")
        compose.onNodeWithContentDescription("Temperaturen verschieben").performTouchInput {
            down(center)
            repeat(40) { moveBy(androidx.compose.ui.geometry.Offset(0f, -far / 30)) }
            up()
        }
        waitForData { overviewOrder.first() == OverviewArea.TEMPERATURES }
        assertEquals(OverviewArea.entries - OverviewArea.TEMPERATURES, container.store.data.value!!.overviewOrder.drop(1))
        backToOverview()
        assertTrue(top("Temperaturen") < top("Frei im Array"))
        openOverviewSettings()
        compose.onNodeWithText("Standard wiederherstellen").performClick()
        waitForData { overviewOrder == OverviewArea.entries }
    }

    @Test fun talkBackMovesASectionByOne() {
        open()
        openOverviewSettings()
        compose.onNodeWithContentDescription("Netzwerk verschieben").performCustomAccessibilityActionWithLabel("Nach oben")
        waitForData { overviewOrder.indexOf(OverviewArea.NETWORK) == 4 }
        compose.onNodeWithContentDescription("Serverbild verschieben")
            .assert(SemanticsMatcher("nur nach unten") { node -> node.config[SemanticsActions.CustomActions].map { it.label } == listOf("Nach unten") })
    }

    @Test fun hiddenSectionsDisappearButProblemsStay() {
        open()
        waitFor("Disk 3 hat Lesefehler")
        openOverviewSettings()
        compose.onNodeWithText("Temperaturen").performClick()
        compose.onNodeWithText("Zustand").performClick()
        waitForData { hiddenOverview == setOf(OverviewArea.TEMPERATURES, OverviewArea.STATUS) }
        compose.onNode(hasText("Serverbild") and isToggleable()).assertDoesNotExist()
        backToOverview()
        compose.onNodeWithText("Temperaturen").assertDoesNotExist()
        compose.onNodeWithText("Disk 3 hat Lesefehler").assertExists()
    }

    @Test fun aDiskOpensWithItsTemperatureLimits() {
        open()
        waitFor("Disk 3 hat Lesefehler")
        compose.onNodeWithText("Disk 3 hat Lesefehler").performClick()
        waitFor("Ab 45 °C warnt Unraid")
        compose.onNodeWithText("Lesefehler").assertExists()
    }

    @Test fun rejectsAnInvalidAddress() {
        open(demo = false)
        waitFor("Server verbinden")
        compose.onNodeWithText("Server verbinden").performClick()
        waitFor("Adresse des Servers")
        compose.onNode(hasSetTextAction()).performTextInput("kein server")
        compose.onNodeWithText("Weiter").performClick()
        waitFor("Das ist keine gültige Adresse.")
    }

    @Test fun setsUpAServerWithASelfSignedCertificate() = FakeUnraid().use { unraid ->
        unraid.server.start()
        val certificate = HeldCertificate.Builder().commonName("tower.local").build()
        TlsFront(unraid.server.port, certificate).use { front ->
            open(demo = false)
            compose.connectServer(front.url, unraid, ApplicationProvider.getApplicationContext<Context>()::getString)
        }
    }

    @Test fun checkingForUpdatesNamesTheResult() {
        open()
        openTab("Container")
        waitFor("Nach Updates suchen")
        compose.onNodeWithText("Nach Updates suchen").performClick()
        // Einmal auf der Karte, einmal in der Meldung.
        compose.waitUntilNodeCount(hasText("2 Updates bereit"), 2, 10_000)
    }

    @Test fun opensContainerDetailsWithLogs() {
        open()
        openTab("Container")
        waitFor("jellyfin")
        compose.onNodeWithText("jellyfin").performClick()
        waitFor("jellyfin/jellyfin:latest")
        compose.onNodeWithText("Log").performClick()
        waitFor("demo: request")
    }

    private companion object {
        const val SLIDER = "Zum Stoppen schieben"
    }
}
