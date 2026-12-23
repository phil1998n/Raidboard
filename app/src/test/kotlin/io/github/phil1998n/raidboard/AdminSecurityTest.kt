// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.view.WindowManager
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.net.sha256
import io.github.phil1998n.raidboard.data.store.AppStore
import io.github.phil1998n.raidboard.data.web.DemoWebAdmin
import io.github.phil1998n.raidboard.data.web.PasswordStore
import io.github.phil1998n.raidboard.data.web.WebSession
import io.github.phil1998n.raidboard.data.web.toShareExport
import io.github.phil1998n.raidboard.data.web.toShareSettings
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.ui.screens.admin.SignInSheet
import io.github.phil1998n.raidboard.ui.state.AwayLimit
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import java.io.File
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.shadows.ShadowDialog

/** Angriffe und Fehlbedienungen rund um die Anmeldung als root. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class AdminSecurityTest {
    @get:Rule val folder = TemporaryFolder()
    @get:Rule val compose = createAndroidComposeRule<androidx.activity.ComponentActivity>()

    private val tower = Server("s", "Tower", ServerAddress("https://tower", "AA"), apiKey = "secret-key")

    private fun passwordAfter(change: (Server) -> Server): String? = runBlocking {
        val store = AppStore(folder.newFile().also { it.delete() }, ReversingCipher)
        store.saveServer(tower, activate = true)
        store.passwords("s").write("rootpass")
        store.saveServer(change(tower))
        store.passwords("s").read()
    }

    @Test fun renamingKeepsTheRememberedPassword() = assertEquals("rootpass", passwordAfter { it.copy(name = "Turm") })

    @Test fun aNewCertificateForgetsTheRememberedPassword() =
        assertNull(passwordAfter { it.copy(local = ServerAddress("https://tower", "BB")) })

    @Test fun aNewAddressForgetsTheRememberedPassword() =
        assertNull(passwordAfter { it.copy(remote = ServerAddress("https://other.example")) })

    /** Sonst macht das nächste Speichern eine geschützte Freigabe für alle offen. */
    @Test fun anUnknownProtectionIsNeverReadAsPublic() {
        val result = runCatching { mapOf("export" to "e", "security" to "restricted").toShareExport() }
        assertTrue("gelesen als ${result.getOrNull()?.security}", result.isFailure)
    }

    @Test fun anUnknownAllocationIsNotReplaced() {
        val result = runCatching { mapOf("name" to "media", "allocator" to "neu").toShareSettings() }
        assertTrue("gelesen als ${result.getOrNull()?.allocation}", result.isFailure)
    }

    /** Das Terminal bleibt gesperrt, wenn darüber ein Anmeldeblatt verschwindet. */
    @Test fun oneScreenNeverLiftsTheProtectionOfAnother() {
        val protection = ScreenProtection()
        protection.request(true)
        protection.request(true)
        protection.request(false)
        assertTrue(protection.active)
        protection.request(false)
        assertFalse(protection.active)
    }

    @Test fun startingTheAppDeletesTheCookiesOfTheWebView() {
        val data = folder.newFolder()
        val cookies = File(data, "app_webview/Default/Cookies").apply { parentFile!!.mkdirs(); writeText("unraid_x") }
        val cached = File(data, "cache/WebView/Default/page").apply { parentFile!!.mkdirs(); writeText("x") }
        val other = File(data, "no_backup/servers.json").apply { parentFile!!.mkdirs(); writeText("{}") }
        deleteWebViewData(data, File(data, "cache"))
        assertFalse(cookies.exists() || cached.exists())
        assertTrue(other.exists())
    }

    @Test fun aLongBreakEndsTheTerminal() = runTest {
        var time = 0L
        var ended = 0
        val away = AwayLimit(this, 1_000, { time }) { ended++ }
        away.left(); time += 900; away.returned()
        advanceUntilIdle()
        assertEquals("kurze Pause", 0, ended)
        away.left(); advanceUntilIdle()
        assertEquals("im Hintergrund abgelaufen", 1, ended)
        away.returned()
        // Im Schlaf steht delay() still, die Uhr nicht.
        away.left(); time += 5_000; away.returned()
        advanceUntilIdle()
        assertEquals(2, ended)
    }

    /** Die Auslastung verbindet sich von selbst immer neu. Jede Anmeldung während der Sperre zählt bei Unraid wieder. */
    @Test fun aBlockedSignInIsNotRepeatedByItself() = FakeUnraid().use { unraid ->
        val certificate = HeldCertificate.Builder().addSubjectAlternativeName("localhost").build()
        unraid.server.useHttps(HandshakeCertificates.Builder().heldCertificate(certificate).build().sslSocketFactory())
        unraid.server.start()
        unraid.web.failedSignIns = 3
        val api = GraphQlUnraidApi(Server("s", "Tower", ServerAddress(unraid.url, certificate.certificate.sha256()), apiKey = "secret-key"))
        val session = WebSession(api::http, object : PasswordStore {
            override suspend fun read() = "rootpass"
            override suspend fun write(password: String?) = Unit
        })
        runBlocking { repeat(3) { runCatching { session.containerStats().first() } } }
        assertEquals(1, unraid.web.signIns.size)
    }

    /** Das Blatt hat ein eigenes Fenster. Dort muss die Sperre für Bildschirmfotos ankommen. */
    @Test fun screenshotsAreBlockedOnTheSignInSheet() {
        var secure by mutableStateOf(false)
        compose.setContent {
            LaunchedEffect(secure) {
                val flag = WindowManager.LayoutParams.FLAG_SECURE
                if (secure) compose.activity.window.addFlags(flag) else compose.activity.window.clearFlags(flag)
            }
            RaidboardTheme { SignInSheet("Tower", DemoWebAdmin { false }, { secure = it }, {}, {}) }
        }
        compose.waitForIdle()
        assertTrue("Activity", compose.activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
        val dialog = ShadowDialog.getLatestDialog()
        assertNotNull(dialog)
        assertTrue("Blatt", dialog.window!!.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
    }
}
