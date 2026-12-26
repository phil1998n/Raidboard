// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.ssh.SshKeys
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.ShareSettings
import io.github.phil1998n.raidboard.AppLanguage
import io.github.phil1998n.raidboard.ui.navigation.Platform
import io.github.phil1998n.raidboard.ui.navigation.RaidboardApp
import io.github.phil1998n.raidboard.ui.state.ShareRules
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import java.security.KeyPair
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** Bedient die Verwaltung gegen den nachgestellten Server und die Demo. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "de-w411dp-h2400dp")
class AdminFlowTest {
    @get:Rule val folder = TemporaryFolder()
    @get:Rule val compose = createComposeRule()

    private val unraid = FakeUnraid()
    private lateinit var container: AppContainer

    private object NoPlatform : Platform {
        override val lockAvailable = true
        override val language = AppLanguage.SYSTEM
        override fun setLanguage(language: AppLanguage) = Unit
        override fun openWebPage(url: String, private: Boolean) = true
        override fun protectScreen(protect: Boolean) = Unit
        override fun returnToApp() = Unit
        override fun confirmLockChange(onConfirmed: () -> Unit) = onConfirmed()
        override var ownerConfirmed by mutableStateOf(true)
        override fun confirmOwner(onConfirmed: () -> Unit) = Unit
    }

    private object NoKeys : SshKeys {
        override fun getOrCreate(serverId: String): KeyPair = FakeSsh.ecKeys()
        override fun delete(serverId: String) = Unit
    }

    @After fun stop() = unraid.close()

    private fun open(demo: Boolean) {
        container = AppContainer(folder.root, ReversingCipher, NoKeys)
        runBlocking {
            if (demo) container.store.activate(Server.DEMO_ID)
            else {
                unraid.server.start()
                container.store.saveServer(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"), activate = true)
            }
        }
        compose.setContent { RaidboardTheme { RaidboardApp(container, NoPlatform) } }
        compose.waitUntilAtLeastOneExists(hasContentDescription("Verwaltung"), 10_000)
        compose.onNodeWithContentDescription("Verwaltung").performClick()
    }

    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)
    private fun tap(text: String) {
        waitFor(text)
        compose.onAllNodes(hasText(text) and hasClickAction()).onFirst().performScrollTo().performClick()
    }

    @Test fun signsInAndChangesAShare() {
        open(demo = false)
        waitFor("Nicht angemeldet")
        tap("Freigaben")
        waitFor("media")
        tap("media")
        waitFor("Als root anmelden")
        compose.onNode(hasSetTextAction()).performTextInput(unraid.web.password)
        compose.onAllNodes(hasText("anmelden", substring = true, ignoreCase = true) and hasClickAction()).onFirst().performClick()
        waitFor("Kommentar")
        compose.onNode(hasSetTextAction() and hasText("Filme")).performTextReplacement("Filme \"neu\"")
        tap("Speichern")
        // waitForIdle lässt den Haupt-Thread weiterarbeiten, sonst käme die Antwort dort nie an.
        compose.waitUntil(10_000) { compose.waitForIdle(); unraid.web.changes.isNotEmpty() }
        val (path, fields) = unraid.web.changes.single()
        assertEquals("/update.htm", path)
        assertEquals("Filme neu", fields["shareComment"])
        assertEquals("1000000", fields["shareFloor"])
        waitFor("Freigaben")
    }

    @Test fun theDemoShowsEveryArea() {
        open(demo = true)
        waitFor("Alles auf Demo-Tower")
        tap("Freigaben")
        waitFor("backup")
        compose.onNodeWithContentDescription("Neue Freigabe").performClick()
        waitFor("Neue Dateien landen auf")
        compose.onNode(hasSetTextAction() and hasText("Name")).performTextInput("1fotos")
        waitFor("Am Anfang steht ein Buchstabe")
        compose.onNode(hasSetTextAction() and hasText("1fotos")).performTextReplacement("Media")
        waitFor("Diesen Namen gibt es schon")
        compose.onNode(hasSetTextAction() and hasText("Media")).performTextReplacement("fotos")
        tap("Anlegen")
        waitFor("backup")
        val share = compose.whileRunning { container.connection.value!!.web.share("fotos") }
        assertNull(share.primaryPool)
        assertEquals(ShareSettings.Secondary.None, share.secondary)
        assertTrue(share.floorKilobytes > 0)
        compose.onNodeWithContentDescription("Zurück").performClick()
        tap("Plugins")
        waitFor("Der Demo-Server hat keine Weboberfläche")
    }

    @Test fun theDemoStartsTheMoverAndPutsDisksToSleep() {
        open(demo = true)
        compose.onNodeWithContentDescription("Speicher").performClick()
        tap("Pools")
        tap("Mover starten")
        waitFor("Mover jetzt starten?")
        compose.onAllNodes(hasText("Mover starten") and hasClickAction()).onLast().performClick()
        waitFor("Läuft gerade")
        tap("Array")
        compose.onNodeWithContentDescription("Array verwalten").performClick()
        waitFor("Alle Platten aufwecken")
        tap("Alle Platten schlafen legen")
        waitFor("schläft")
    }

    @Test fun showsSmartValuesInPlainWords() {
        open(demo = true)
        compose.onNodeWithContentDescription("Übersicht").performClick()
        compose.onNodeWithContentDescription("Speicher").performClick()
        compose.waitUntilAtLeastOneExists(hasContentDescription("Disk 3", substring = true), 10_000)
        compose.onNode(hasContentDescription("Disk 3", substring = true)).performClick()
        compose.onAllNodes(hasText("Disk 3, ", substring = true) and hasClickAction()).onFirst().performClick()
        tap("SMART-Werte")
        waitFor("Ersetzte Sektoren")
        waitFor("Einzelne Werte fallen auf")
    }

    @Test fun searchesAndFiltersTheFullLog() {
        open(demo = true)
        compose.onNodeWithContentDescription("Container").performClick()
        tap("jellyfin")
        tap("Ganzes Log")
        waitFor("40 Zeilen")
        tap("Warnungen und Fehler")
        waitFor("3 Zeilen")
        compose.onNodeWithContentDescription("Im Log suchen").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("UPSTREAM")
        waitFor("1 Zeile")
        waitFor("did not answer")
    }

    @Test fun hidesAnOpenTerminalAgainAfterALongBreak() {
        NoPlatform.ownerConfirmed = true
        open(demo = false)
        compose.whileRunning { container.connection.filterNotNull().first().terminal.confirmHostKey("ecdsa-sha2-nistp256 AAAA") }
        tap("Terminal")
        waitFor("Über SSH anmelden")
        NoPlatform.ownerConfirmed = false
        waitFor("Bestätige kurz")
        compose.onNodeWithText("Über SSH anmelden").assertDoesNotExist()
        NoPlatform.ownerConfirmed = true
        waitFor("Über SSH anmelden")
    }

    @Test fun theOverviewOpensTheTerminalBehindTheScreenLock() {
        NoPlatform.ownerConfirmed = false
        open(demo = false)
        compose.whileRunning { container.connection.value!!.terminal.confirmHostKey("ecdsa-sha2-nistp256 AAAA") }
        compose.onNodeWithContentDescription("Übersicht").performClick()
        val button = hasContentDescription("Terminal von Tower öffnen")
        compose.waitUntilAtLeastOneExists(button, 10_000)
        compose.onNode(button).performClick()
        waitFor("Bestätige kurz")
        compose.onNodeWithText("Über SSH anmelden").assertDoesNotExist()
        NoPlatform.ownerConfirmed = true
        waitFor("Über SSH anmelden")
    }

    @Test fun viewOnlyOffersNothing() {
        open(demo = true)
        waitFor("Alles auf Demo-Tower")
        compose.whileRunning { container.store.setViewOnly(true) }
        waitFor("„Nur ansehen“ ist an")
        compose.onNodeWithText("Terminal").assertDoesNotExist()
        compose.onNodeWithText("Plugins").assertDoesNotExist()
    }

    @Test fun rejectsNamesUnraidWouldReject() {
        val pools = listOf("cache")
        fun check(name: String) = ShareRules.check(name, setOf("media"), pools)
        assertNull(check("Fotos-2026_a.b"))
        listOf("ä", "a b", "a/b", "9a", "a.", "disk1", "user", "flash", "a".repeat(41)).forEach { assertEquals(it, ShareRules.NameProblem.INVALID, check(it)) }
        assertEquals(ShareRules.NameProblem.TAKEN, check("Cache"))
        assertTrue(ShareRules.isPool("cache") && !ShareRules.isPool("cache2") && !ShareRules.isPool("tank~special"))
    }
}
