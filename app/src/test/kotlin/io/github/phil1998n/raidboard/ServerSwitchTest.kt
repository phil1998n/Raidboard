// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.activity.ComponentActivity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.ui.navigation.Platform
import io.github.phil1998n.raidboard.ui.navigation.RaidboardApp
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import java.time.Instant
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** Eine Seite gehört zu dem Server, für den sie geöffnet wurde, auch wenn der wechselt, während eine andere darüberliegt. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "de-w411dp-h2400dp")
class ServerSwitchTest {
    @get:Rule val folder = TemporaryFolder()
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val container by lazy { AppContainer(folder.root, ReversingCipher) }
    private val alpha = fake()
    private val beta = fake()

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

    private fun fake() = FakeUnraid().apply {
        server.start()
        web.plugin = { """{"ok":true}""" }
        logFiles["raidboard.json"] = PluginTest.status(Instant.now().epochSecond)
    }

    @Before fun start() {
        runBlocking {
            container.store.saveServer(Server("2", "Beta", ServerAddress(beta.url), apiKey = "secret-key"), activate = true)
            container.store.saveServer(Server("1", "Alpha", ServerAddress(alpha.url), apiKey = "secret-key"), activate = true)
        }
        compose.setContent { RaidboardTheme { RaidboardApp(container, NoPlatform) } }
        waitFor("Alpha")
        signIn(alpha)
    }

    @After fun stop() {
        alpha.close()
        beta.close()
    }

    private fun signIn(unraid: FakeUnraid) = compose.whileRunning { container.connection.value!!.let { it.web.signIn(unraid.web.password, false, it.web.address()) } }
    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)
    private fun isShown(text: String) = compose.onAllNodes(hasText(text)).fetchSemanticsNodes().isNotEmpty()

    private fun tap(text: String) {
        waitFor(text)
        compose.onAllNodes(hasText(text) and hasClickAction() and !isToggleable()).onLast().performScrollTo().performClick()
    }

    private fun settle() {
        compose.waitForIdle()
        Thread.sleep(500)
        compose.waitForIdle()
    }

    /** Wie ein Tipp auf eine Benachrichtigung. */
    private fun openNotifications(id: String) {
        container.openNotifications(id)
        compose.waitUntil(10_000) { container.connection.value?.server?.id == id && container.notificationsToOpen.value == null }
        settle()
    }

    private fun back() {
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        settle()
    }

    @Test fun thePluginPageClosesInsteadOfChangingTheOldServer() {
        compose.onNodeWithContentDescription("Einstellungen").performClick()
        tap("Raidboard-Plugin")
        waitFor("Plugin läuft")
        tap("Geplante Aktionen")
        waitFor("Das Plugin führt diese Aktionen aus")
        openNotifications("2")
        fun onOverview() = compose.onAllNodes(hasContentDescription("Einstellungen") and hasClickAction()).fetchSemanticsNodes().isNotEmpty()
        repeat(4) {
            assertEquals("Schritt $it zurück", false, isShown("Plugin läuft"))
            if (!onOverview()) back()
        }
        // Neu geöffnet gehört die Seite zu Beta.
        signIn(beta)
        waitFor("Beta")
        compose.onNodeWithContentDescription("Einstellungen").performClick()
        tap("Raidboard-Plugin")
        waitFor("Plugin läuft")
        compose.onAllNodes(isToggleable()).onFirst().performScrollTo().performClick()
        repeat(20) { if (beta.web.changes.isEmpty()) settle() }
        assertEquals(listOf("setting"), beta.web.changes.map { it.second["action"] })
        assertEquals(emptyList<Any>(), alpha.web.changes.toList())
    }

    @Test fun anOpenShareClosesToo() {
        compose.onNodeWithContentDescription("Verwaltung").performClick()
        tap("Freigaben")
        tap("media")
        waitFor("Kommentar")
        openNotifications("1")
        openNotifications("2")
        back()
        assertEquals(false, isShown("Kommentar"))
    }
}
