package io.github.phil1998n.raidboard

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.ui.navigation.Platform
import io.github.phil1998n.raidboard.ui.navigation.RaidboardApp
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import kotlinx.coroutines.runBlocking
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
        override val lockAvailable = true
        override fun openWebPage(url: String, private: Boolean) = true
        override fun protectScreen(protect: Boolean) = Unit
        override fun returnToApp() = Unit
        override fun confirmLockChange(onConfirmed: () -> Unit) = onConfirmed()
    }

    private lateinit var container: AppContainer

    private fun open(demo: Boolean = true) {
        container = AppContainer(folder.root, ReversingCipher)
        if (demo) runBlocking { container.store.activate(Server.DEMO_ID) }
        compose.setContent { RaidboardTheme { RaidboardApp(container, NoPlatform) } }
    }

    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)

    @Test fun startsWithWelcomeAndOpensTheDemo() {
        open(demo = false)
        waitFor("Demo ansehen")
        compose.onNodeWithText("Demo ansehen").performClick()
        waitFor("Demo-Tower")
        waitFor("7 von 8 laufen")
    }

    @Test fun stoppingTheArrayNamesWhatEndsAndThenStops() {
        open()
        waitFor("Speicher")
        compose.onNodeWithText("Speicher").performClick()
        waitFor("Array stoppen")
        compose.onNodeWithText("Array stoppen").performClick()
        waitFor("Laufende Container: 7")
        compose.onNodeWithText("Laufende VMs: 1").assertExists()
        compose.onNode(hasText("Array stoppen") and hasAnyAncestor(isDialog())).performClick()
        waitFor("Array starten")
    }

    @Test fun viewOnlyHidesEveryAction() {
        open()
        runBlocking { container.store.setViewOnly(true) }
        waitFor("Speicher")
        compose.onNodeWithText("Speicher").performClick()
        waitFor("Nur ansehen")
        compose.onNodeWithText("Array stoppen").assertDoesNotExist()
        compose.onNodeWithText("VMs").performClick()
        waitFor("Home Assistant")
        compose.onNodeWithText("Stoppen").assertDoesNotExist()
    }

    @Test fun rejectsAnInvalidAddress() {
        open(demo = false)
        waitFor("Server hinzufügen")
        compose.onNodeWithText("Server hinzufügen").performClick()
        waitFor("Adresse des Servers")
        compose.onNode(hasSetTextAction()).performTextInput("kein server")
        compose.onNodeWithText("Weiter").performClick()
        waitFor("Das ist keine gültige Adresse.")
    }

    @Test fun opensContainerDetailsWithLogs() {
        open()
        waitFor("Docker")
        compose.onAllNodesWithText("Docker").onLast().performClick()
        waitFor("jellyfin")
        compose.onNodeWithText("jellyfin").performClick()
        waitFor("jellyfin/jellyfin:latest")
        waitFor("demo: request")
    }
}
