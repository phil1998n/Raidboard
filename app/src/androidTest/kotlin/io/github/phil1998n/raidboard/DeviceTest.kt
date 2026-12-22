package io.github.phil1998n.raidboard

import android.os.Build
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.github.phil1998n.raidboard.data.auth.AuthorizationFlow
import io.github.phil1998n.raidboard.data.net.ServerProbe
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.store.AppStore
import io.github.phil1998n.raidboard.data.store.KeystoreCipher
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.ArrayState
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAddress
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Prüft auf echtem Android, was lokale Tests nur nachbilden: Keystore, TLS, localhost und die Bedienung. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class DeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private fun string(id: Int, vararg args: Any) = context.getString(id, *args)
    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 20_000)

    @Test fun keystoreEncryptsAndDecrypts() {
        val cipher = KeystoreCipher()
        val first = cipher.encrypt("schlüssel-1")
        assertFalse("schlüssel" in first)
        assertNotEquals("jede Verschlüsselung ist anders", first, cipher.encrypt("schlüssel-1"))
        assertEquals("schlüssel-1", KeystoreCipher().decrypt(first))
        assertTrue(runCatching { cipher.decrypt(first.dropLast(6) + "AAAAA=") }.isFailure)
    }

    @Test fun storeSurvivesAReopen() = runBlocking {
        val file = File(context.noBackupFilesDir, "device-test.json").also { it.delete() }
        AppStore(file, KeystoreCipher()).saveServer(Server("1", "T", ServerAddress("https://a"), apiKey = "geheim"))
        assertFalse("geheim" in file.readText())
        val store = AppStore(file, KeystoreCipher()).also { it.load() }
        assertEquals("geheim", store.data.value!!.servers.single().apiKey)
        file.delete()
        Unit
    }

    @Test fun confirmsASelfSignedCertificateAndControlsTheServer() = FakeUnraid().use { unraid ->
        // Bewusst ein fremder Name, wie bei einem Zugriff über die IP-Adresse.
        val certificate = HeldCertificate.Builder().commonName("tower.local").addSubjectAlternativeName("tower.local").build()
        val url = if (Build.VERSION.SDK_INT >= 29) {
            unraid.server.useHttps(HandshakeCertificates.Builder().heldCertificate(certificate).build().sslSocketFactory())
            unraid.server.start()
            unraid.url
        } else {
            unraid.server.start()
            TlsFront(unraid.server.port, certificate).url
        }
        runBlocking {
            val failure = runCatching { ServerProbe().check(ServerAddress(url)) }.exceptionOrNull()
            assertTrue("$failure", failure is ApiFailure.CertificateUntrusted)
            assertTrue(unraid.keysSeen.isEmpty())
            val address = ServerAddress(url, (failure as ApiFailure.CertificateUntrusted).certificate.sha256)
            val api = GraphQlUnraidApi(Server("s", "T", address, apiKey = "secret-key"))
            assertEquals("Tower", api.system().hostname)
            assertEquals(7.5, withTimeout(15_000) { api.containerStats().first() }.second.cpuPercent, 0.0)
            api.run(ServerAction.StopArray)
            assertEquals(ArrayState.STOPPED, api.storage().state)
            api.close()

            val other = GraphQlUnraidApi(Server("s", "T", address.copy(pinnedCertificate = "00"), apiKey = "secret-key"))
            val changed = runCatching { other.system() }.exceptionOrNull()
            assertTrue("$changed", changed is ApiFailure.CertificateChanged)
            other.close()
        }
    }

    @Test fun receivesTheKeyOnLocalhost() = runBlocking {
        AuthorizationFlow("ok").use { flow ->
            val page = flow.authorizationUrl("https://tower.local", allowControl = true).toHttpUrl()
            val key = async(Dispatchers.IO) { flow.awaitKey() }
            val target = "${page.queryParameter("redirect_uri")}?api_key=k1&state=${page.queryParameter("state")}"
            val status = async(Dispatchers.IO) { (URL(target).openConnection() as HttpURLConnection).responseCode }
            assertEquals(200, withTimeout(15_000) { status.await() })
            assertEquals("k1", withTimeout(15_000) { key.await() })
        }
    }

    @Test fun demoWorksAndSurvivesARecreation() {
        val container = (context.applicationContext as RaidboardApplication).container
        runBlocking { container.store.activate(null) }
        waitFor(string(R.string.welcome_demo))
        compose.onNodeWithText(string(R.string.welcome_demo)).performClick()
        waitFor(string(R.string.hero_free))
        compose.activityRule.scenario.recreate()
        waitFor(string(R.string.hero_free))
        assertNull(container.store.data.value!!.servers.firstOrNull())
    }
}
