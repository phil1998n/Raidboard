// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.app.Activity
import android.app.job.JobScheduler
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.LinkAddress
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.RouteInfo
import android.widget.FrameLayout
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.widget.*
import java.io.File
import java.net.InetAddress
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
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowNetworkCapabilities

/** Was das Widget zeigt, wann es fragt und vor allem, wann nicht. */
@RunWith(AndroidJUnit4::class)
class WidgetTest {
    @get:Rule val folder = TemporaryFolder()
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val manager = AppWidgetManager.getInstance(context)
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val unraid = FakeUnraid()
    private lateinit var container: AppContainer
    private lateinit var widgets: Widgets
    private val file get() = File(folder.root, "widgets.json")

    @Before fun start() {
        unraid.server.start()
        container = AppContainer(folder.root, ReversingCipher)
        widgets = Widgets(context, container, WidgetStore(file))
        useNetwork("192.168.178.1")
    }

    @After fun stop() = unraid.close()

    private fun addWidget() = shadowOf(manager).createWidget(ServerWidget::class.java, R.layout.widget_small)

    private fun useNetwork(gateway: String, transport: Int = NetworkCapabilities.TRANSPORT_WIFI) {
        val network = connectivity.activeNetwork!!
        shadowOf(connectivity).setNetworkCapabilities(network, ShadowNetworkCapabilities.newInstance().also { shadowOf(it).addTransportType(transport) })
        shadowOf(connectivity).setLinkProperties(network, link(gateway))
    }

    private fun link(gateway: String) = LinkProperties().apply {
        interfaceName = "wlan0"
        val router = InetAddress.getByName(gateway)
        addRoute(RouteInfo::class.java.getConstructor(IpPrefix::class.java, InetAddress::class.java, String::class.java).newInstance(null, router, "wlan0"))
        val address = LinkAddress::class.java.getConstructor(InetAddress::class.java, Int::class.java)
            .newInstance(InetAddress.getByName(gateway.substringBeforeLast('.') + ".77"), 24)
        LinkProperties::class.java.getMethod("addLinkAddress", LinkAddress::class.java).invoke(this, address)
    }

    private suspend fun httpServer(id: String = "1") = Server(id, "Tower", ServerAddress(unraid.url), apiKey = "secret-key")
        .also { container.store.saveServer(it, activate = true) }

    private suspend fun values(id: Int) = widgets.content(id) as WidgetContent.Values

    /** Alle Texte in allen Größen, wie der Startbildschirm sie bekommt. */
    private suspend fun texts(id: Int): String {
        val views = widgetViews(context, id, widgets.content(id), null)
        val found = mutableListOf<String>()
        fun collect(view: android.view.View) {
            if (view is TextView) found += view.text.toString()
            if (view is android.view.ViewGroup) repeat(view.childCount) { collect(view.getChildAt(it)) }
        }
        listOf(150f to 150f, 340f to 170f, 340f to 460f).forEach { (width, height) -> collect(views.show(context, width, height)) }
        return found.joinToString("\n")
    }

    @Test fun anExplicitRefreshShowsStatusAndTemperatures() = runBlocking {
        val id = addWidget()
        httpServer()
        widgets.refresh(asked = "1")
        val snapshot = values(id).data.snapshot!!
        assertEquals(41, snapshot.parityPercent)
        assertEquals(40, snapshot.temperatures.single().celsius)
        val texts = texts(id)
        listOf("Tower", "Parity check, 41 %", "40 °C", "Disk 1", "35 °C", "asleep").forEach { assertTrue("$it fehlt in\n$texts", it in texts) }
        assertEquals("nur lesende Abfragen", setOf("Probe", "Array", "TemperatureLimits", "Identity", "Temperatures"), unraid.operations.toSet())
        val stored = file.readText()
        listOf("secret-key", unraid.url).forEach { assertFalse(it, it in stored) }
    }

    @Test fun inTheBackgroundHttpIsOffUntilAllowed() = runBlocking {
        addWidget()
        httpServer()
        widgets.refresh(asked = "1")
        unraid.operations.clear()
        widgets.refresh()
        assertEquals(emptyList<String>(), unraid.operations.toList())
    }

    @Test fun inAForeignNetworkHttpIsNeverAskedInTheBackground() = runBlocking {
        val id = addWidget()
        httpServer()
        widgets.configure(id, WidgetSettings("1", httpInBackground = true))
        widgets.refresh()
        assertEquals("ohne bekanntes Netz", emptyList<String>(), unraid.operations.toList())
        widgets.refresh(asked = "1")
        unraid.operations.clear()
        widgets.refresh()
        assertTrue("im bekannten Netz", "Array" in unraid.operations)
        val before = values(id).data
        unraid.operations.clear()
        useNetwork("192.168.1.1")
        widgets.refresh()
        useNetwork("192.168.178.1", NetworkCapabilities.TRANSPORT_CELLULAR)
        widgets.refresh()
        useNetwork("192.168.178.1", NetworkCapabilities.TRANSPORT_VPN)
        widgets.refresh()
        assertEquals("im fremden Netz geht nichts hinaus, auch keine Probe", emptyList<String>(), unraid.operations.toList())
        assertEquals("der alte Stand bleibt mit seiner Uhrzeit", before, values(id).data)
    }

    @Test fun turningOnTheLockEmptiesEveryWidget() = runBlocking {
        val id = addWidget()
        httpServer()
        container.store.setLockEnabled(true)
        widgets.configure(id, WidgetSettings("1", showWhenLocked = true))
        widgets.refresh(asked = "1")
        assertNotNull("ausdrücklich freigegeben", values(id).data.snapshot)
        container.store.setLockEnabled(false)
        widgets.synchronize()
        container.store.setLockEnabled(true)
        widgets.synchronize()
        assertEquals(WidgetContent.Locked, widgets.content(id))
        assertFalse("auch der Name verschwindet", "Tower" in texts(id))
        assertFalse("und die gespeicherten Werte", "snapshot" in file.readText())
        unraid.operations.clear()
        widgets.refresh(asked = "1")
        assertEquals("gesperrt wird nicht gefragt", emptyList<String>(), unraid.operations.toList())
        assertNull(widgets.serverOf(id))
    }

    @Test fun aFullStorageNeitherCrashesNorKeepsValuesVisible() = runBlocking {
        val id = addWidget()
        httpServer()
        // Unter einer Datei lässt sich nichts anlegen, jedes Speichern scheitert.
        val broken = Widgets(context, container, WidgetStore(File(folder.newFile(), "widgets.json")))
        broken.draw()
        fun name() = shadowOf(manager).getViewFor(id).findViewById<TextView>(R.id.widget_name).text.toString()
        assertEquals("Tower", name())
        container.store.setLockEnabled(true)
        broken.launch { synchronize() }.join()
        assertEquals("Raidboard", name())
    }

    @Test fun theLockAppliesBeforeTheWidgetsNoticeIt() = runBlocking {
        val id = addWidget()
        httpServer()
        widgets.configure(id, WidgetSettings("1", showWhenLocked = true))
        widgets.refresh(asked = "1")
        container.store.setLockEnabled(true)
        assertEquals(WidgetContent.Locked, widgets.content(id))
    }

    @Test fun removingTheServerDeletesItsValues() = runBlocking {
        val id = addWidget()
        httpServer()
        widgets.configure(id, WidgetSettings("1"))
        widgets.refresh(asked = "1")
        container.removeServer("1")
        widgets.synchronize()
        assertEquals(WidgetContent.ServerRemoved, widgets.content(id))
        assertFalse("snapshot" in file.readText())
    }

    @Test fun aChangedCertificateIsOnlyReported() = runBlocking {
        val id = addWidget()
        val certificate = HeldCertificate.Builder().commonName("tower.local").build()
        FakeUnraid().use { secure ->
            secure.server.useHttps(HandshakeCertificates.Builder().heldCertificate(certificate).build().sslSocketFactory())
            secure.server.start()
            val server = Server("2", "Sicher", ServerAddress(secure.url, "00"), apiKey = "secret-key")
            container.store.saveServer(server, activate = true)
            widgets.refresh(asked = "2")
            widgets.refresh()
            assertEquals(WidgetProblem.CHECK_APP, values(id).data.problem)
            assertTrue(context.getString(R.string.widget_check_app) in texts(id))
            assertEquals(emptyList<String?>(), secure.keysSeen.toList())
            assertEquals("00", container.store.data.value!!.servers.single().local.pinnedCertificate)
        }
    }

    @Test fun oldValuesStayMarkedWhenTheServerIsGone() = runBlocking {
        val id = addWidget()
        httpServer()
        widgets.refresh(asked = "1")
        val before = values(id).data.snapshot
        unraid.server.close()
        widgets.refresh(asked = "1")
        assertEquals(before, values(id).data.snapshot)
        assertEquals(WidgetProblem.OFFLINE, values(id).data.problem)
        assertTrue("These values are old" in texts(id))
    }

    @Test fun aDamagedFileStartsOver() = runBlocking {
        file.writeText("{kaputt")
        val id = addWidget()
        assertEquals(WidgetContent.NoServer, widgets.content(id))
    }

    @Test fun thePeriodicJobExistsOnlyWithAWidget() {
        val jobs = context.getSystemService(JobScheduler::class.java)
        widgets.schedule()
        assertTrue(jobs.allPendingJobs.isEmpty())
        addWidget()
        widgets.schedule()
        assertTrue(jobs.allPendingJobs.single().isPeriodic)
    }

    @Test fun setupRejectsForeignWidgetsAndCountsAsCancelled() {
        shadowOf(context as android.app.Application).grantPermissions(android.Manifest.permission.HIDE_OVERLAY_WINDOWS)
        val intent = Intent(context, WidgetSetupActivity::class.java).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 4711)
        val activity = Robolectric.buildActivity(WidgetSetupActivity::class.java, intent).create().get()
        assertTrue(activity.isFinishing)
        assertEquals(Activity.RESULT_CANCELED, shadowOf(activity).resultCode)
        val valid = Intent(context, WidgetSetupActivity::class.java).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, addWidget())
        val open = Robolectric.buildActivity(WidgetSetupActivity::class.java, valid).create().get()
        assertFalse(open.isFinishing)
        assertEquals(Activity.RESULT_CANCELED, shadowOf(open).resultCode)
    }
}

/** Baut die Ansicht wie der Startbildschirm für eine bestimmte Größe in dp auf. */
internal fun android.widget.RemoteViews.show(context: Context, width: Float, height: Float): android.view.View {
    val parent = FrameLayout(context)
    val chosen = javaClass.getDeclaredMethod("getRemoteViewsToApply", Context::class.java, android.util.SizeF::class.java)
        .apply { isAccessible = true }.invoke(this, context, android.util.SizeF(width, height)) as android.widget.RemoteViews
    val view = chosen.apply(context, parent)
    val density = context.resources.displayMetrics.density
    fun exactly(dp: Float) = android.view.View.MeasureSpec.makeMeasureSpec((dp * density).toInt(), android.view.View.MeasureSpec.EXACTLY)
    parent.addView(view)
    parent.measure(exactly(width), exactly(height))
    parent.layout(0, 0, parent.measuredWidth, parent.measuredHeight)
    return parent
}
