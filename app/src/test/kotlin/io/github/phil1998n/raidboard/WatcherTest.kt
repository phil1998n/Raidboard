// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.app.Notification
import android.app.NotificationManager
import android.app.job.JobScheduler
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.LinkAddress
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.RouteInfo
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.FakeUnraid.Companion.notification
import io.github.phil1998n.raidboard.domain.Importance
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.ServerNotification
import io.github.phil1998n.raidboard.watch.*
import java.io.File
import java.net.InetAddress
import java.time.Instant
import kotlinx.coroutines.runBlocking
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

/** Benachrichtigungen aufs Handy: was gemeldet wird, was geheim bleibt und wann der Schlüssel hinausgeht. */
@RunWith(AndroidJUnit4::class)
class WatcherTest {
    @get:Rule val folder = TemporaryFolder()
    private val context: Context = ApplicationProvider.getApplicationContext()
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val jobs = context.getSystemService(JobScheduler::class.java)
    private val unraid = FakeUnraid()
    private val file by lazy { File(folder.root, "watch.json") }
    private lateinit var container: AppContainer
    private lateinit var watcher: Watcher
    private lateinit var server: Server

    @Before fun start() = runBlocking {
        unraid.server.start()
        useWifi("192.168.178.1")
        container = AppContainer(folder.root, ReversingCipher)
        watcher = Watcher(context, container, WatchStore(file))
        server = Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key")
        container.store.saveServer(server, activate = true)
    }

    @After fun stop() = unraid.close()

    private fun useWifi(gateway: String) = connectivity.useWifi(gateway)

    private suspend fun enable(http: Boolean = true) {
        watcher.setEnabled(server, true).join()
        if (http) watcher.setHttpInBackground(server, true).join()
        watcher.check(asked = "1")
    }

    private fun shown() = manager.activeNotifications.map { it.notification }
    private fun Notification.title() = extras.getCharSequence(Notification.EXTRA_TITLE).toString()
    private fun Notification.text() = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()

    @Test fun nothingIsAskedUnlessSomeoneTurnsItOn() = runBlocking {
        watcher.check()
        assertEquals(emptyList<String>(), unraid.operations.toList())
        assertNull(jobs.getPendingJob(Watcher.PERIODIC_JOB))
        enable()
        val job = jobs.getPendingJob(Watcher.PERIODIC_JOB)!!
        assertTrue("übersteht einen Neustart", job.isPersisted)
        assertEquals(15 * 60_000L, job.intervalMillis)
        watcher.setEnabled(server, false).join()
        assertNull(jobs.getPendingJob(Watcher.PERIODIC_JOB))
    }

    @Test fun onlyNewMessagesAreReportedAndReadOnesDisappear() = runBlocking {
        unraid.alerts = listOf(notification("old", "2026-12-20T10:00:00.000Z"))
        enable()
        assertEquals("Vorhandenes ist nicht neu", 0, shown().size)
        unraid.alerts += notification("new", "2026-12-21T10:00:00.000Z", "Disk 4 is hot")
        watcher.check()
        assertEquals(listOf("Disk 4 is hot"), shown().map { it.text() })
        watcher.check()
        assertEquals(1, shown().size)
        // Am Server gelesen. Eine alte aus dem Archiv zurückgeholte ist keine neue.
        unraid.alerts = listOf(notification("restored", "2026-12-01T10:00:00.000Z"))
        watcher.check()
        assertEquals(0, shown().size)
        assertFalse("kein Text im Speicher", "Disk" in file.readText())
    }

    @Test fun manyMessagesBecomeOne() = runBlocking {
        enable()
        unraid.alerts = (1..8).map { notification("n$it", "2026-12-21T10:00:0$it.000Z") }
        watcher.check()
        assertEquals(listOf("8 new messages"), shown().map { it.title() })
    }

    @Test fun nothingIsReadableOnTheLockScreenOrWithAppLock() = runBlocking {
        enable()
        unraid.alerts = listOf(notification("a", "2026-12-21T10:00:00.000Z"))
        watcher.check()
        val open = shown().single()
        assertEquals(Notification.VISIBILITY_PRIVATE, open.visibility)
        assertEquals("There is news from your server.", open.publicVersion.text())
        manager.cancelAll()
        container.store.setLockEnabled(true)
        unraid.alerts += notification("b", "2026-12-22T10:00:00.000Z", "Geheimer Text")
        watcher.check()
        val locked = shown().single()
        assertEquals("Raidboard" to "There is news from your server.", locked.title() to locked.text())
        assertFalse(locked.extras.toString().contains("Tower"))
        assertFalse(locked.extras.toString().contains("Geheim"))
    }

    @Test fun anOutageIsReportedOnceAndOnlyAtHome() = runBlocking {
        enable()
        val port = unraid.server.port
        unraid.server.close()
        useWifi("192.168.1.1")
        repeat(3) { watcher.check(asked = "1") }
        assertEquals("fremdes Netz", 0, shown().size)
        useWifi("192.168.178.1")
        watcher.check()
        assertEquals("ein Aussetzer zählt noch nicht", 0, shown().size)
        repeat(3) { watcher.check() }
        assertEquals(listOf("Tower is not reachable"), shown().map { it.title() })
        FakeUnraid().use { back ->
            back.server.start(port)
            watcher.check()
            assertEquals(listOf("Tower is reachable again"), shown().map { it.title() })
        }
    }

    @Test fun aRejectedKeyIsReportedOnce() = runBlocking {
        enable()
        unraid.answers["Alerts"] = { FakeUnraid.error("Invalid key", "UNAUTHENTICATED") }
        repeat(2) { watcher.check() }
        assertEquals(listOf("Tower can no longer be checked"), shown().map { it.title() })
        assertEquals(WatchProblem.CHECK_APP, watcher.data.value!!.servers.getValue("1").problem)
    }

    @Test fun theKeyStaysAtHomeOverHttp() = runBlocking {
        enable(http = false)
        assertTrue("ausdrücklich verlangt", "Alerts" in unraid.operations)
        unraid.keysSeen.clear()
        watcher.check()
        assertEquals("ohne Erlaubnis nie", emptyList<String?>(), unraid.keysSeen.toList())
        watcher.setHttpInBackground(server, true).join()
        useWifi("192.168.1.1")
        watcher.check()
        assertEquals("fremdes Netz", emptyList<String?>(), unraid.keysSeen.toList())
        useWifi("192.168.178.1")
        watcher.check()
        assertTrue(unraid.keysSeen.isNotEmpty())
    }

    @Test fun removingTheServerForgetsEverything() = runBlocking {
        enable()
        unraid.alerts = listOf(notification("a", "2026-12-21T10:00:00.000Z"))
        watcher.check()
        assertEquals(1, shown().size)
        container.removeServer("1")
        watcher.check()
        assertEquals(0, shown().size)
        assertEquals(emptyMap<String, WatchedServer>(), watcher.data.value!!.servers)
    }

    @Test fun blockedNotificationsAskNothing() = runBlocking {
        enable()
        shadowOf(manager).setNotificationsEnabled(false)
        unraid.operations.clear()
        watcher.check()
        assertEquals(emptyList<String>(), unraid.operations.toList())
    }

    @Test fun aTapOnlyLeavesAWishBehind() {
        val app = context as RaidboardApplication
        val activity = Robolectric.buildActivity(WatchOpenActivity::class.java, Intent().putExtra("server", "1")).create().get()
        assertEquals("1", app.container.notificationsToOpen.value)
        assertNull("MainActivity bekommt keine Angaben", shadowOf(activity).nextStartedActivity.extras)
        app.container.notificationsOpened()
    }

    @Test fun aMessageWithoutTimeIsReportedOnce() {
        val item = ServerNotification("x", "t", "s", "", Importance.ALERT, null, false)
        val base = WatchedServer().answered(emptyList(), 1).first
        val (next, events) = base.answered(listOf(item), 2)
        assertEquals(listOf(WatchEvent.News(listOf(item))), events)
        val archived = next.answered(emptyList(), 3).first
        assertEquals(emptyList<WatchEvent>(), archived.answered(listOf(item), 4).second)
        assertEquals("gleiche Sekunde", 1, WatchedServer(since = 5_000).answered(listOf(item.copy(timestamp = Instant.ofEpochMilli(5_000))), 6).second.size)
    }
}

/** Verbindet das Testgerät mit einem WLAN hinter diesem Router. */
internal fun ConnectivityManager.useWifi(gateway: String) {
    val network = activeNetwork!!
    shadowOf(this).setNetworkCapabilities(
        network, ShadowNetworkCapabilities.newInstance().also { shadowOf(it).addTransportType(NetworkCapabilities.TRANSPORT_WIFI) },
    )
    shadowOf(this).setLinkProperties(network, LinkProperties().apply {
        interfaceName = "wlan0"
        val router = InetAddress.getByName(gateway)
        addRoute(RouteInfo::class.java.getConstructor(IpPrefix::class.java, InetAddress::class.java, String::class.java).newInstance(null, router, "wlan0"))
        val address = LinkAddress::class.java.getConstructor(InetAddress::class.java, Int::class.java).newInstance(InetAddress.getByName(gateway.substringBeforeLast('.') + ".77"), 24)
        LinkProperties::class.java.getMethod("addLinkAddress", LinkAddress::class.java).invoke(this, address)
    })
}
