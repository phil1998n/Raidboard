// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.app.job.JobScheduler
import android.appwidget.AppWidgetManager
import android.content.Context
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.LinkAddress
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.RouteInfo
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.net.sha256
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.widget.*
import java.io.File
import java.net.InetAddress
import java.time.Duration
import kotlinx.coroutines.runBlocking
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowNetworkCapabilities
import org.robolectric.shadows.ShadowSystemClock

/** Welches Netz das Widget für das eigene hält. Davon hängt ab, ob der Schlüssel im Hintergrund über http gehen darf. */
@RunWith(AndroidJUnit4::class)
class WidgetNetworkTest {
    @get:Rule val folder = TemporaryFolder()
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val unraid = FakeUnraid()
    private lateinit var container: AppContainer
    private lateinit var widgets: Widgets
    private var id = 0

    @Before fun start() {
        container = AppContainer(folder.root, ReversingCipher)
        widgets = Widgets(context, container, WidgetStore(File(folder.root, "widgets.json")))
        id = shadowOf(AppWidgetManager.getInstance(context)).createWidget(ServerWidget::class.java, R.layout.widget_small)
    }

    @After fun stop() = unraid.close()

    private fun use(network: android.net.Network, gateway: String, vararg transports: Int) {
        shadowOf(connectivity).setNetworkCapabilities(
            network, ShadowNetworkCapabilities.newInstance().also { caps -> transports.forEach { shadowOf(caps).addTransportType(it) } },
        )
        shadowOf(connectivity).setLinkProperties(network, link(gateway))
    }

    private fun useWifi(gateway: String) = use(connectivity.activeNetwork!!, gateway, NetworkCapabilities.TRANSPORT_WIFI)

    private fun link(gateway: String) = LinkProperties().apply {
        interfaceName = "wlan0"
        val router = InetAddress.getByName(gateway)
        addRoute(RouteInfo::class.java.getConstructor(IpPrefix::class.java, InetAddress::class.java, String::class.java).newInstance(null, router, "wlan0"))
        val address = LinkAddress::class.java.getConstructor(InetAddress::class.java, Int::class.java)
            .newInstance(InetAddress.getByName(gateway.substringBeforeLast('.') + ".77"), 24)
        LinkProperties::class.java.getMethod("addLinkAddress", LinkAddress::class.java).invoke(this, address)
    }

    private suspend fun add(server: Server) {
        container.store.saveServer(server, activate = true)
        widgets.configure(id, WidgetSettings("1", httpInBackground = true))
    }

    @Test fun aNetworkReachedOnlyThroughTheRemoteAddressIsNotHome() = runBlocking {
        val certificate = HeldCertificate.Builder().commonName("tower.example").addSubjectAlternativeName("localhost").build()
        val port = java.net.ServerSocket(0).use { it.localPort }
        FakeUnraid().use { remote ->
            remote.server.useHttps(HandshakeCertificates.Builder().heldCertificate(certificate).build().sslSocketFactory())
            remote.server.start()
            val pin = certificate.certificate.sha256()
            useWifi("192.168.1.1")
            add(Server("1", "Tower", ServerAddress("http://127.0.0.1:$port"), ServerAddress(remote.url, pin), apiKey = "secret-key"))
            widgets.refresh(asked = "1")
            assertNotNull("unterwegs über https erreicht", (widgets.content(id) as WidgetContent.Values).data.snapshot)
            // Im selben fremden WLAN antwortet jetzt jemand unter der Heimadresse.
            unraid.server.start(port)
            widgets.refresh()
            assertEquals(emptyList<String?>(), unraid.keysSeen.toList())
        }
    }

    @Test fun aNetworkReachedThroughAVpnIsNotHomeWithoutIt() = runBlocking {
        unraid.server.start()
        val active = connectivity.activeNetwork!!
        val below = connectivity.allNetworks.first { it != active }
        use(active, "10.8.0.1", NetworkCapabilities.TRANSPORT_VPN, NetworkCapabilities.TRANSPORT_WIFI)
        use(below, "192.168.1.1", NetworkCapabilities.TRANSPORT_WIFI)
        add(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"))
        widgets.refresh(asked = "1")
        assertTrue("Array" in unraid.operations)
        unraid.keysSeen.clear()
        // Das VPN bricht ab, das fremde WLAN bleibt.
        shadowOf(connectivity).setNetworkCapabilities(below, null)
        useWifi("192.168.1.1")
        widgets.refresh()
        assertEquals(emptyList<String?>(), unraid.keysSeen.toList())
    }

    private fun requested() = context.getSystemService(JobScheduler::class.java).allPendingJobs.single { it.id == Widgets.REFRESH_JOB }.extras

    @Test fun aRequestCountsOnlyInTheNetworkWhereItWasMade() = runBlocking {
        unraid.server.start()
        useWifi("192.168.178.1")
        add(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"))
        widgets.requestRefresh("1")
        // Android führt den Auftrag erst aus, als schon ein anderes WLAN da ist.
        val before = connectivity.activeNetwork
        @Suppress("DEPRECATION")
        shadowOf(connectivity).setActiveNetworkInfo(connectivity.getNetworkInfo(ConnectivityManager.TYPE_WIFI))
        assertNotEquals(before, connectivity.activeNetwork)
        useWifi("192.168.1.1")
        widgets.run(requested())
        assertEquals(emptyList<String?>(), unraid.keysSeen.toList())
    }

    @Test fun aRequestExpires() = runBlocking {
        unraid.server.start()
        useWifi("192.168.178.1")
        add(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"))
        widgets.requestRefresh("1")
        ShadowSystemClock.advanceBy(Duration.ofMinutes(3))
        widgets.run(requested())
        assertEquals(emptyList<String?>(), unraid.keysSeen.toList())
        widgets.requestRefresh("1")
        widgets.run(requested())
        assertTrue("frisch verlangt", "Array" in unraid.operations)
    }

    @Test fun aRequestWithoutANetworkIsNotCarriedIntoTheNextOne() = runBlocking {
        unraid.server.start()
        useWifi("192.168.178.1")
        add(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"))
        val jobs = context.getSystemService(JobScheduler::class.java).apply { cancelAll() }
        @Suppress("DEPRECATION")
        val wifi = connectivity.getNetworkInfo(ConnectivityManager.TYPE_WIFI)
        shadowOf(connectivity).setActiveNetworkInfo(null)
        widgets.onAppLeft()
        assertTrue(jobs.allPendingJobs.isEmpty())
        widgets.requestRefresh("1")
        val extras = requested()
        shadowOf(connectivity).setActiveNetworkInfo(wifi)
        useWifi("192.168.1.1")
        widgets.run(extras)
        assertEquals(emptyList<String?>(), unraid.keysSeen.toList())
    }
}
