// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.core.net.toUri
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.transfer.ShareActivity
import io.github.phil1998n.raidboard.transfer.isForeignContent
import io.github.phil1998n.raidboard.ui.navigation.Platform
import io.github.phil1998n.raidboard.ui.navigation.RaidboardApp
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** Bedient den Dateimanager und „Teilen an Raidboard“ am Demo-Server. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "de-w411dp-h2400dp")
class FilesFlowTest {
    @get:Rule val folder = TemporaryFolder()
    @get:Rule val compose = createComposeRule()

    private val app: RaidboardApplication = ApplicationProvider.getApplicationContext()
    private lateinit var container: AppContainer

    private object NoPlatform : Platform {
        override val lockAvailable = true
        override val language = AppLanguage.SYSTEM
        override fun setLanguage(language: AppLanguage) = Unit
        override fun openWebPage(url: String, private: Boolean) = true
        override fun protectScreen(protect: Boolean) = Unit
        override fun returnToApp() = Unit
        override fun confirmLockChange(onConfirmed: () -> Unit) = onConfirmed()
        override val ownerConfirmed = true
        override fun confirmOwner(onConfirmed: () -> Unit) = onConfirmed()
    }

    @Before fun open() {
        container = AppContainer(folder.root, ReversingCipher)
        runBlocking { container.store.activate(Server.DEMO_ID) }
        compose.setContent { RaidboardTheme { RaidboardApp(container, NoPlatform) } }
        compose.waitUntilAtLeastOneExists(hasContentDescription("Verwaltung"), 10_000)
    }

    private fun openFiles() {
        compose.onNodeWithContentDescription("Verwaltung").performClick()
        tap("Dateien")
        waitFor("documents")
    }

    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)
    private fun waitUntilGone(text: String) = compose.waitUntilDoesNotExist(hasText(text), 10_000)
    private fun tap(text: String) {
        val node = hasText(text) and hasClickAction() and isEnabled()
        compose.waitUntilAtLeastOneExists(node, 10_000)
        compose.onAllNodes(node).onLast().performClick()
    }
    private fun press(description: String) {
        compose.waitUntilAtLeastOneExists(hasContentDescription(description), 10_000)
        compose.onAllNodes(hasContentDescription(description)).onLast().performClick()
    }
    private fun type(text: String) {
        compose.waitUntilAtLeastOneExists(hasSetTextAction() and hasText("Name"), 10_000)
        compose.onNode(hasSetTextAction() and hasText("Name")).performTextReplacement(text)
    }

    /** Eine zweite Sitzung sieht nur ihre eigenen Demo-Dateien, deshalb zählt hier, was die Seite zeigt. */
    @Test fun browsesShowsAndChangesFiles() {
        openFiles()
        tap("documents")
        tap("network.txt")
        waitFor("Demo-Tower  192.0.2.10")
        press("Zurück")

        tap("Neuer Ordner")
        type("a/b")
        waitFor("Dieser Name geht nicht")
        type("Rechnungen")
        tap("Anlegen")
        waitFor("Rechnungen")

        press("Mehr zu todo.md")
        tap("Umbenennen")
        type("network.txt")
        tap("Umbenennen")
        waitFor("Der Name ist schon vergeben")
        press("Mehr zu todo.md")
        tap("Umbenennen")
        type("offen.md")
        tap("Umbenennen")
        waitFor("offen.md")
        waitUntilGone("todo.md")
    }

    @Test fun movesDeletesAndRestores() {
        openFiles()
        tap("documents")
        press("Mehr zu todo.md")
        tap("Verschieben")
        waitFor("1 Eintrag verschieben")
        compose.onNode(hasText("Hierher verschieben")).assertIsNotEnabled()
        tap("Manuals")
        tap("Hierher verschieben")
        waitFor("1 Eintrag verschoben")
        press("Mehr zu todo.md")
        tap("In den Papierkorb")
        waitFor("bis du ihn leerst")
        tap("In den Papierkorb")
        waitUntilGone("todo.md")

        press("Weitere Aktionen")
        tap("Papierkorb")
        waitFor("aus documents/Manuals")
        tap("todo.md")
        tap("Wiederherstellen")
        waitFor("Zurück in documents/Manuals/todo.md")
        waitFor("Der Papierkorb ist leer")
        press("Zurück")
        waitFor("todo.md")
    }

    @Test fun opensFromTheOverview() {
        press("Dateien von Demo-Tower öffnen")
        waitFor("documents")
        press("Zurück")
        compose.waitUntilAtLeastOneExists(hasContentDescription("Dateien von Demo-Tower öffnen"), 10_000)
    }

    @Test fun viewOnlyShowsNoFileManager() {
        compose.waitUntilAtLeastOneExists(hasContentDescription("Dateien von Demo-Tower öffnen"), 10_000)
        compose.whileRunning { container.store.setViewOnly(true) }
        compose.waitUntilDoesNotExist(hasContentDescription("Dateien von Demo-Tower öffnen"), 10_000)
        compose.onNodeWithContentDescription("Verwaltung").performClick()
        waitFor("„Nur ansehen“ ist an")
        compose.onNodeWithText("Dateien").assertDoesNotExist()
        container.uploadLater(listOf("content://com.example.photos/1".toUri()))
        compose.waitUntil(10_000) { container.filesToUpload.value == null }
    }

    @Test fun sharedFilesLookForAFolder() {
        val file = "content://com.example.photos/1".toUri()
        shadowOf(app.contentResolver).registerInputStreamSupplier(file) { "hallo".byteInputStream() }
        container.uploadLater(listOf(file))
        waitFor("1 Datei hochladen")
        waitFor("Öffne zuerst eine Freigabe")
        compose.onNode(hasText("Hier hochladen")).assertIsNotEnabled()
        tap("media")
        tap("Hier hochladen")
        waitFor("1 Datei hochgeladen")
        // Die App nennt keinen Namen, dann gilt ein fester.
        waitFor("file")
        assertNull(container.filesToUpload.value)
    }

    @Test fun takesOnlyFilesOfOtherApps() {
        val own = app.packageName
        listOf("file:///data/data/$own/no_backup/servers.json", "content://$own.files/x", "content://0@$own.files/x", "content:///x", "https://a/b", "android.resource://x/1")
            .forEach { assertFalse(it, isForeignContent(it.toUri(), own)) }
        assertTrue(isForeignContent("content://media/external/1".toUri(), own))
        assertTrue(isForeignContent("content://10@media/external/1".toUri(), own))
    }

    @Test fun handsSharedFilesToTheApp() {
        fun share(intent: Intent): Activity = Robolectric.buildActivity(ShareActivity::class.java, intent).create().get().also { assertTrue(it.isFinishing) }
        val good = "content://com.example.photos/1".toUri()
        val bad = "file:///data/data/${app.packageName}/no_backup/servers.json".toUri()
        try {
            val activity = share(Intent(Intent.ACTION_SEND_MULTIPLE).putParcelableArrayListExtra(Intent.EXTRA_STREAM, arrayListOf<Uri>(good, bad, good)))
            assertEquals(listOf(good), app.container.filesToUpload.value)
            val next = shadowOf(activity).nextStartedActivity
            assertEquals(ComponentName(app, MainActivity::class.java), next.component)
            assertEquals(1, next.clipData!!.itemCount)
            app.container.uploadLater(null)

            listOf(
                Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, bad), Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, "Text"),
                Intent(Intent.ACTION_SEND), Intent(Intent.ACTION_VIEW, good),
            ).forEach {
                assertNull(shadowOf(share(it)).nextStartedActivity)
                assertNull(app.container.filesToUpload.value)
            }
        } finally {
            app.container.uploadLater(null)
        }
    }

    @Test fun survivesAppsThatShareWithoutPermission() {
        class Refused : ShareActivity() {
            override fun startActivity(intent: Intent?) = throw SecurityException("UID 10 does not have permission to content://com.example/1")
        }
        val intent = Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, "content://com.example/1".toUri())
        val activity = Robolectric.buildActivity(Refused::class.java, intent).create().get()
        assertTrue(activity.isFinishing)
        assertNull(app.container.filesToUpload.value)
        assertEquals(app.getString(R.string.share_nothing), org.robolectric.shadows.ShadowToast.getTextOfLatestToast())
    }
}
