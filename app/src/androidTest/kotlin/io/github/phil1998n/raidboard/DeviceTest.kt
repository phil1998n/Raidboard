// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.Manifest
import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.NetworkOnMainThreadException
import android.os.ParcelFileDescriptor
import android.os.Process
import android.provider.DocumentsContract
import android.util.Log
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import androidx.activity.compose.setContent
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.webkit.WebViewFeature
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.auth.AuthorizationFlow
import io.github.phil1998n.raidboard.data.net.LocalWaker
import io.github.phil1998n.raidboard.data.net.ServerHttpClient
import io.github.phil1998n.raidboard.data.net.ServerProbe
import io.github.phil1998n.raidboard.data.net.sha256
import io.github.phil1998n.raidboard.data.ssh.DemoFiles
import io.github.phil1998n.raidboard.data.ssh.KeystoreSshKeys
import io.github.phil1998n.raidboard.data.ssh.LogBuffer
import io.github.phil1998n.raidboard.data.ssh.LogEntry
import io.github.phil1998n.raidboard.data.ssh.SshAccess
import io.github.phil1998n.raidboard.data.ssh.SshSettingsStore
import io.github.phil1998n.raidboard.data.store.AppStore
import io.github.phil1998n.raidboard.data.store.KeystoreCipher
import io.github.phil1998n.raidboard.data.web.parseMoverRunning
import io.github.phil1998n.raidboard.data.web.parseSmart
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.ArrayState
import io.github.phil1998n.raidboard.domain.BrowserSession
import io.github.phil1998n.raidboard.domain.FileFailure
import io.github.phil1998n.raidboard.domain.FilePath
import io.github.phil1998n.raidboard.domain.FileSession
import io.github.phil1998n.raidboard.domain.MacAddress
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.SshFailure
import io.github.phil1998n.raidboard.domain.SshSettings
import io.github.phil1998n.raidboard.domain.TerminalLogin
import io.github.phil1998n.raidboard.domain.TerminalTarget
import io.github.phil1998n.raidboard.transfer.SharedFiles
import io.github.phil1998n.raidboard.transfer.UploadSource
import io.github.phil1998n.raidboard.transfer.downloadInto
import io.github.phil1998n.raidboard.ui.components.FloatingSheet
import io.github.phil1998n.raidboard.ui.screens.admin.ServerBrowser
import io.github.phil1998n.raidboard.ui.screens.admin.WebUiActions
import io.github.phil1998n.raidboard.ui.screens.admin.WebUiScreen
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import io.github.phil1998n.raidboard.work.TransferJob
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.Socket
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Prüft auf echtem Android, was lokale Tests nur nachbilden: Keystore, TLS, localhost und die Bedienung. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class DeviceTest {
    @get:Rule(order = 0) val hangs = HangReport()
    @get:Rule(order = 1) val compose = createAndroidComposeRule<MainActivity>()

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
        val url = unraid.startWithTls(certificate)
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

    private fun FakeUnraid.startWithTls(certificate: HeldCertificate): String {
        if (Build.VERSION.SDK_INT >= 29) {
            server.useHttps(HandshakeCertificates.Builder().heldCertificate(certificate).build().sslSocketFactory())
            server.start()
            return url
        }
        server.start()
        return TlsFront(server.port, certificate).url
    }

    /** Hält fest, warum das Schließen einen eigenen Thread braucht, und dass die folgenden Tests es merken würden. */
    @Test fun androidForbidsClosingTlsOnTheMainThread() = FakeUnraid().use { unraid ->
        val certificate = HeldCertificate.Builder().commonName("tower.local").build()
        val url = unraid.startWithTls(certificate)
        val http = ServerHttpClient(ServerAddress(url, certificate.certificate.sha256()))
        val body = """{"query":"{__typename}"}""".toRequestBody("application/json".toMediaType())
        http.queries.newCall(Request.Builder().url("$url/graphql").post(body).build()).execute().close()
        runBlocking {
            val failure = withContext(Dispatchers.Main) { runCatching { http.queries.connectionPool.evictAll() } }.exceptionOrNull()
            assertTrue("$failure", failure is NetworkOnMainThreadException)
        }
    }

    @Test fun setsUpAServerThroughTheInterface() = FakeUnraid().use { unraid ->
        val certificate = HeldCertificate.Builder().commonName("tower.local").build()
        val url = unraid.startWithTls(certificate)
        val store = (context.applicationContext as RaidboardApplication).container.store
        fun forget() = runBlocking {
            store.data.value?.servers.orEmpty().forEach { store.removeServer(it.id) }
            store.activate(null)
        }
        forget()
        try {
            compose.connectServer(url, unraid) { string(it) }
            // Beim Wechsel zwischen zwei Servern schließt die Oberfläche die Verbindungen der Kurzfassungen.
            val first = store.data.value!!.servers.single()
            runBlocking { store.saveServer(first.copy(id = "second", name = "Zweiter"), activate = true) }
            waitFor("Zweiter")
            val seen = unraid.operations.count { it == "System" }
            compose.waitUntil(20_000) { unraid.operations.count { it == "System" } >= seen + 2 }
            runBlocking { store.removeServer(first.id) }
            compose.waitUntil(20_000) { compose.onAllNodesWithText(first.name).fetchSemanticsNodes().isEmpty() }
            waitFor(string(R.string.hero_free))
        } finally {
            forget()
        }
    }

    @Test fun opensTheKeyListenerOnTheMainThread() = runBlocking {
        withContext(Dispatchers.Main) { AuthorizationFlow("ok").close() }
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

    /** Vor Android 12 stellt die App um, danach das System. Beides erstellt die Activity neu. */
    @Test fun followsTheChosenTheme() {
        fun night(): Int {
            var mode = 0
            compose.activityRule.scenario.onActivity { mode = it.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK }
            return mode
        }
        fun choose(theme: AppTheme) = compose.activityRule.scenario.onActivity { it.setTheme(theme) }
        val before = night()
        try {
            choose(AppTheme.DARK)
            compose.waitUntil(20_000) { night() == Configuration.UI_MODE_NIGHT_YES }
            choose(AppTheme.LIGHT)
            compose.waitUntil(20_000) { night() == Configuration.UI_MODE_NIGHT_NO }
        } finally {
            choose(AppTheme.SYSTEM)
        }
        compose.waitUntil(20_000) { night() == before }
    }

    /** JSch braucht Verfahren, die Android anders mitbringt als ein PC, und der Schlüssel liegt im echten Keystore. */
    @Test fun signsInOverSshWithAKeystoreKey() {
        val home = File(context.noBackupFilesDir, "ssh-test").also { it.deleteRecursively(); it.mkdirs() }
        val keys = KeystoreSshKeys()
        try {
            FakeSsh(home).use { ssh ->
                var settings = SshSettings(ssh.port)
                val store = object : SshSettingsStore {
                    override suspend fun read() = settings
                    override suspend fun write(settings: SshSettings) = replace(settings)
                    private fun replace(new: SshSettings) { settings = new }
                }
                val access = SshAccess(Server("ssh-test", "T", ServerAddress("https://127.0.0.1"), apiKey = "k"), store, keys) { false }
                val target = TerminalTarget(TerminalTarget.Kind.SERVER)
                runBlocking {
                    val unknown = runCatching { access.open(TerminalLogin.Password("", false), target, 80, 24) }.exceptionOrNull()
                    assertTrue("$unknown", unknown is SshFailure.HostKeyUnknown)
                    assertEquals(ssh.fingerprint, (unknown as SshFailure.HostKeyUnknown).fingerprint)
                    access.confirmHostKey(unknown.hostKey)
                    withTimeout(30_000) { access.open(TerminalLogin.Password(ssh.password, installKey = true), target, 80, 24) }.close()
                    assertTrue(settings.keyInstalled)
                    repeat(3) { withTimeout(30_000) { access.open(TerminalLogin.Key, target, 80, 24) }.close() }
                    assertEquals(1, ssh.passwordsSeen.size)
                    assertTrue(access.forgetKey())
                }
            }
        } finally {
            keys.delete("ssh-test")
            home.deleteRecursively()
        }
    }

    /** Ab Android 14 ein Auftrag, davor ein Dienst. Beides lässt Android nur unter eigenen Bedingungen zu. */
    @Test fun aTransferShowsItsNotificationUntilItEnds() {
        if (Build.VERSION.SDK_INT >= 33) {
            InstrumentationRegistry.getInstrumentation().uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
        }
        val container = (context.applicationContext as RaidboardApplication).container
        val notifications = context.getSystemService(NotificationManager::class.java)
        fun shown() = notifications.activeNotifications.filter { it.notification.extras.getString(Notification.EXTRA_TITLE) == string(R.string.transfer_uploading, "urlaub.jpg") }
        fun held() = if (Build.VERSION.SDK_INT >= 34) TransferJob.isRunning else shown().any { it.notification.flags and Notification.FLAG_FOREGROUND_SERVICE != 0 }
        val gate = CountDownLatch(1)
        val files = SharedFiles(DemoFiles(), container.scope)
        waitFor(string(R.string.app_name))
        val source = UploadSource("urlaub.jpg", 5) {
            gate.await(60, TimeUnit.SECONDS)
            "hallo".byteInputStream()
        }
        try {
            container.transfers.upload("demo", files, FilePath(listOf("media")), listOf(source))
            compose.waitUntil(20_000) { shown().isNotEmpty() }
            compose.waitUntil(20_000) { held() }
        } finally {
            gate.countDown()
        }
        compose.waitUntil(20_000) { container.transfers.active.value.isEmpty() && shown().isEmpty() && !held() }
        // Kleine Dateien sind fertig, bevor Android Auftrag oder Dienst startet. Das darf die App nicht mitreißen.
        repeat(10) { number ->
            container.transfers.upload("demo", files, FilePath(listOf("media")), listOf(UploadSource("klein$number", 5) { "hallo".byteInputStream() }))
            Thread.sleep(number * 30L)
        }
        compose.waitUntil(20_000) { container.transfers.active.value.isEmpty() && !held() }
        assertTrue("urlaub.jpg" in runBlocking { files.list(FilePath(listOf("media"))) }.map { it.name })
        files.release()
    }

    private fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command),
    ).use { it.readBytes().toString(Charsets.UTF_8) }

    /** Ohne Compose, denn nach dem Schließen gibt es keine Seite mehr. */
    private fun waitUntil(what: String, done: () -> Boolean) {
        val end = System.currentTimeMillis() + 40_000
        while (!done()) {
            if (System.currentTimeMillis() > end) fail(what)
            Thread.sleep(50)
        }
    }

    /** Das Recht an einem gewählten Ordner hängt an der Seite. Mehrere Dateien müssen auch danach noch ankommen. */
    @Test fun savesTheRestAfterTheAppIsClosed() {
        waitFor(string(R.string.app_name))
        val container = (context.applicationContext as RaidboardApplication).container
        val tests = InstrumentationRegistry.getInstrumentation().context.packageName
        val (kept, other) = listOf("kept", "other").map { DocumentsContract.buildTreeDocumentUri("$tests.documents", it) }
        fun mayWrite(uri: Uri) = context.checkUriPermission(uri, Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_WRITE_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED
        shell("am start -n $tests/io.github.phil1998n.raidboard.GrantActivity --es app ${context.packageName}")
        waitUntil("Rechte erteilt") { mayWrite(kept) && mayWrite(other) }

        val strict = Build.VERSION.SDK_INT >= 34
        val gate = CountDownLatch(1)
        val session = object : FileSession by DemoFiles() {
            override suspend fun download(file: FilePath, target: OutputStream, onProgress: (Long, Long) -> Unit) = withContext(Dispatchers.IO) {
                gate.await(60, TimeUnit.SECONDS)
                if (file.name == "halb.txt") throw FileFailure.NotFound()
                target.write(file.name.toByteArray())
            }
        }
        val files = SharedFiles(session, container.scope)
        try {
            val names = listOf("eins.txt", "halb.txt", "zwei.txt")
            container.transfers.download("demo", files, names.map { context.contentResolver.downloadInto(kept, FilePath(listOf("media", it)), 8) })
            context.getSystemService(ActivityManager::class.java).appTasks.forEach { it.finishAndRemoveTask() }
            shell("input keyevent KEYCODE_HOME")
            // Android 8 lässt das Recht der geschlossenen Seite im Test bestehen. Dort zeigt der Test nur, dass alles ankommt.
            if (strict) waitUntil("Ohne laufende Übertragung endet das Recht") { !mayWrite(other) }
            else Thread.sleep(5_000).also { Log.i("DeviceTest", "Recht ohne Übertragung noch da: ${mayWrite(other)}") }
        } finally {
            gate.countDown()
        }
        waitUntil("fertig") { container.transfers.active.value.isEmpty() }
        assertEquals("eins.txt", shell("run-as $tests cat files/kept/eins.txt"))
        assertEquals("zwei.txt", shell("run-as $tests cat files/kept/zwei.txt"))
        assertFalse("halb.txt" in shell("run-as $tests ls files/kept"))
        waitUntil("Recht zurückgegeben") { context.contentResolver.persistedUriPermissions.isEmpty() && !(strict && mayWrite(kept)) }
        files.release()
    }

    @Test fun theDemoTerminalAnswers() {
        val container = (context.applicationContext as RaidboardApplication).container
        runBlocking { container.store.activate(Server.DEMO_ID) }
        try {
            openAdmin()
            tap(string(R.string.terminal))
            // Die Leiste mit Zusatztasten gibt es nur bei offener Sitzung.
            compose.waitUntilAtLeastOneExists(hasContentDescription("PgUp") or hasText("Esc"), 20_000)
            compose.onNodeWithText("/").performClick()
            compose.onNodeWithText("Ctrl").performClick()
            compose.activityRule.scenario.recreate()
            compose.waitUntilAtLeastOneExists(hasText("Esc"), 20_000)
        } finally {
            runBlocking { container.store.activate(null) }
        }
    }

    /** Die Textmuster laufen auf Android in einer anderen Bibliothek als im lokalen Test. */
    @Test fun readsLogsAndSmartValuesOnAndroid() {
        val lines = LogBuffer().apply {
            "2026-12-23T21:40:00Z \u001B[31m[ERR] rot\u001B[0m\nlevel=warn x\n0 errors\n".toByteArray().let { add(it, it.size) }
        }.snapshot()
        assertEquals(listOf("[ERR] rot", "level=warn x", "0 errors"), lines.map { it.text })
        assertEquals(listOf(LogEntry.Level.ERROR, LogEntry.Level.WARNING, LogEntry.Level.NORMAL), lines.map { it.level })
        val report = parseSmart("<tr class='warn'><td>-</td><td>Temperature</td><td colspan='8'>70 Celsius</td></tr>", "")
        assertEquals("70 Celsius", report.attributes.single().raw)
        assertEquals(true, parseMoverRunning("<input type=\"submit\" name=\"cmdStartMover\" value=\"Move\" disabled>"))
        assertEquals("1c:2d:3e:4f:5a:6b", MacAddress.parse("1C-2D-3E-4F-5A-6B").toString())
    }

    @Test fun sendsTheWakeSignalOnlyIntoTheLocalNetwork() {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        @Suppress("DEPRECATION")
        val local = connectivity.allNetworks.any {
            val found = connectivity.getNetworkCapabilities(it) ?: return@any false
            found.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || found.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        }
        val sent = runBlocking(Dispatchers.Main) { LocalWaker(connectivity).wake(listOf(MacAddress.parse("1c:2d:3e:4f:5a:6b")!!)) }
        assertEquals(local, sent)
    }

    @Test fun showsTheWebInterfaceWithTheConfirmedCertificateOnly() = FakeUnraid().use { unraid ->
        val certificate = HeldCertificate.Builder().commonName("tower.local").build()
        val address = ServerAddress(unraid.startWithTls(certificate), certificate.certificate.sha256())
        val container = (context.applicationContext as RaidboardApplication).container
        try {
            runBlocking {
                container.store.saveServer(Server("web", "Web-Tower", address, apiKey = "secret-key"), activate = true)
                val connection = withTimeout(15_000) { container.connection.first { it?.server?.id == "web" } }!!
                connection.web.signIn(unraid.web.password, remember = false)
            }
            openAdmin()
            tap(string(R.string.web_ui_full))
            if (!webDetour) return@use waitFor(string(R.string.web_ui_outdated))
            compose.waitUntil(30_000) { "/Dashboard" in unraid.web.pagesInWebView }

            // Unter demselben Namen antwortet jetzt ein Server mit einem anderen Zertifikat, bestätigt ist nur das erste.
            FakeUnraid().use { stranger ->
                val url = stranger.startWithTls(HeldCertificate.Builder().commonName("tower.local").build())
                val session = BrowserSession(ServerAddress(url, address.pinnedCertificate), "unraid_test=${unraid.web.session}", connect = ServerHttpClient(ServerAddress(url))::connect)
                compose.runOnUiThread {
                    compose.activity.setContent { WebUiScreen("x", "/Dashboard", session, WebUiActions({}, {}, { _, _ -> null }, {}, {})) }
                }
                waitFor(string(R.string.web_ui_certificate))
                assertEquals("nichts darf bei ihm ankommen", 0, stranger.server.requestCount)
            }
        } finally {
            runBlocking {
                container.removeServer("web")
                container.store.activate(null)
            }
        }
    }

    /** Ohne HTTPS verbindet die Webansicht nie selbst, sondern nur durch die geprüften Verbindungen der App. */
    @Test fun theWebInterfaceOverHttpUsesOnlyCheckedConnections() = FakeUnraid().use { unraid ->
        unraid.server.start()
        unraid.web.session = "s1"
        val opened = AtomicInteger()
        val http = ServerHttpClient(ServerAddress(unraid.url))
        val session = BrowserSession(http.address, "unraid_test=s1") { http.connect().also { opened.incrementAndGet() } }
        fun show(path: String, session: BrowserSession) = compose.runOnUiThread {
            compose.activity.setContent { key(path) { WebUiScreen("x", path, session, WebUiActions({}, {}, { _, _ -> null }, {}, {})) } }
        }
        show("/Dashboard", session)
        if (webDetour) {
            compose.waitUntil(30_000) { "/Dashboard" in unraid.web.pagesInWebView }
            assertTrue(opened.get() > 0)
            // Lässt die App keine Verbindung mehr zu, kommt auch von der Webansicht nichts an.
            show("/Main", BrowserSession(http.address, "unraid_test=s1") { throw IOException("anderes Netz") })
            waitFor(string(R.string.web_ui_failed))
            assertTrue("/Main" !in unraid.web.pagesInWebView)
        } else {
            waitFor(string(R.string.web_ui_outdated))
            assertEquals(0, unraid.server.requestCount)
        }
    }

    /** Eine Seite darf nennen, was sie will: Verbunden wird nur mit der Adresse des Servers. */
    @Test fun theWebInterfaceConnectsOnlyToItsServer() = FakeUnraid().use { unraid ->
        assumeTrue(webDetour)
        FakeUnraid().use { other ->
            other.server.start()
            val certificate = HeldCertificate.Builder().commonName("tower.local").addSubjectAlternativeName("localhost").build()
            val address = ServerAddress(unraid.startWithTls(certificate), certificate.certificate.sha256())
            TlsFront(other.server.port, certificate).use { front ->
                unraid.web.session = "s1"
                unraid.web.redirects["/moved"] = "${front.url}/moved"
                // Meldet „/tried“, sobald alles Fremde beendet und der eigene Kanal offen ist.
                unraid.web.extras["/Dashboard"] = """<script>
                    var open = 6; function done() { if (--open == 0) new Image().src = '/tried'; }
                    function image(url) { var i = new Image(); i.onload = i.onerror = done; i.src = url; }
                    image('${front.url}/image'); image('/moved');
                    new WebSocket('${address.url.replace("https", "wss")}/sub/dockerload').onopen = done;
                    new WebSocket('${front.url.replace("https", "wss")}/channel').onclose = done;
                    fetch('${front.url}/data', { mode: 'no-cors', credentials: 'include' }).then(done, done);
                    </script><iframe src="${front.url}/frame" onload="done()"></iframe>"""
                val session = BrowserSession(address, "unraid_test=s1", connect = ServerHttpClient(address)::connect)
                compose.runOnUiThread {
                    compose.activity.setContent { WebUiScreen("x", "/Dashboard", session, WebUiActions({}, {}, { _, _ -> null }, {}, {})) }
                }
                compose.waitUntil(60_000) { "/tried" in unraid.web.pagesInWebView }
                assertEquals(0, other.server.requestCount)
            }
        }
    }

    /** Bei einem schnellen Seitenwechsel schließt die alte Seite erst nach dem Öffnen der neuen. */
    @Test fun closingTheOldPageKeepsTheChecksOfTheNewOne() {
        assumeTrue(webDetour)
        val listener = object : ServerBrowser.Listener {
            override fun onProgress(percent: Int) = Unit
            override fun onHistory(back: Boolean) = Unit
            override fun onProblem(text: Int?) = Unit
            override fun onSessionExpired() = Unit
            override fun onExternal(url: String) = Unit
            override fun onDownload(url: String, fileName: String) = Unit
            override fun onChooseFile(params: WebChromeClient.FileChooserParams, callback: ValueCallback<Array<Uri>>) = false
        }
        FakeUnraid().use { unraid ->
            unraid.server.start()
            unraid.web.session = "s1"
            val http = ServerHttpClient(ServerAddress(unraid.url))
            val opened = AtomicInteger()
            fun browser(connect: () -> Socket) = ServerBrowser(compose.activity, BrowserSession(http.address, "unraid_test=s1", connect = connect), listener)
            lateinit var new: ServerBrowser
            compose.runOnUiThread {
                val old = browser(http::connect).apply { open("/Dashboard") }
                new = browser { http.connect().also { opened.incrementAndGet() } }.apply { open("/Main") }
                old.close()
            }
            try {
                compose.waitUntil(30_000) { "/Main" in unraid.web.pagesInWebView }
                assertTrue(opened.get() > 0)
            } finally {
                compose.runOnUiThread { new.close() }
            }
        }
    }

    /** Das Blatt liegt in einem eigenen Fenster. Dort muss es der Tastatur selbst ausweichen. */
    @Test fun theKeyboardDoesNotCoverASheet() {
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("settings put secure show_ime_with_hard_keyboard 1").close()
        compose.runOnUiThread {
            compose.activity.setContent {
                RaidboardTheme {
                    FloatingSheet({}) {
                        repeat(30) { Text("Zeile $it") }
                        TextField("", {}, Modifier.testTag("Feld"))
                        Text("Ende")
                    }
                }
            }
        }
        waitFor("Zeile 0")
        compose.onNodeWithTag("Feld").performScrollTo().performClick()
        val view = (compose.onNodeWithTag("Feld").fetchSemanticsNode().root as ViewRootForTest).view.rootView
        fun keyboard() = ViewCompat.getRootWindowInsets(view)?.getInsets(WindowInsetsCompat.Type.ime())?.bottom ?: 0
        compose.waitUntil(20_000) { keyboard() > 0 }
        fun bottom(node: SemanticsNodeInteraction) = node.fetchSemanticsNode().run { positionInWindow.y + size.height }
        compose.waitUntil(10_000) { bottom(compose.onNodeWithTag("Feld")) <= view.height - keyboard() }
        compose.onNodeWithText("Ende").performScrollTo()
        compose.waitUntil(10_000) { bottom(compose.onNodeWithText("Ende")) <= view.height - keyboard() }
    }

    /** Kennt die Webansicht dieses Geräts den Umweg über die App? Android 8 im Emulator ist dafür zu alt. */
    private val webDetour get() = WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE) && WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE_REVERSE_BYPASS)

    private fun openAdmin() {
        compose.waitUntilAtLeastOneExists(hasContentDescription(string(R.string.nav_admin)), 20_000)
        compose.onNode(hasContentDescription(string(R.string.nav_admin)) and hasClickAction()).performClick()
        waitFor(string(R.string.shares_text))
    }

    private fun tap(text: String) {
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText(text) and hasClickAction())
        compose.onNode(hasText(text) and hasClickAction()).performClick()
    }
}
