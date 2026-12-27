// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.lifecycle.viewModelScope
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.ActionResult
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.net.broadcastOf
import io.github.phil1998n.raidboard.data.net.magicPacket
import io.github.phil1998n.raidboard.data.store.AppStore
import io.github.phil1998n.raidboard.data.web.parseMoverRunning
import io.github.phil1998n.raidboard.data.web.parseSmart
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.ui.state.ServerViewModel
import io.github.phil1998n.raidboard.ui.state.WakeState
import java.io.File
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith

/** Mover, Plattenschlaf, SMART-Werte und Wake-on-LAN. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(AndroidJUnit4::class)
class DrivesAndWakeTest {
    @get:Rule val folder = TemporaryFolder()
    private val unraid = FakeUnraid().apply { server.start() }
    private val web get() = unraid.web
    private var viewOnly = false
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val connection by lazy {
        ServerConnection(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"), scope, { viewOnly }, spinCheckInterval = 5.milliseconds)
    }

    @After fun stop() {
        scope.cancel()
        unraid.close()
    }

    private suspend fun signIn() = connection.web.signIn(web.password, remember = false, allowUnencrypted = UnencryptedConsent(ServerAddress(unraid.url), 0))

    private suspend fun run(action: ServerAction): ActionResult = coroutineScope {
        val result = async(start = CoroutineStart.UNDISPATCHED) { connection.results.first() }
        connection.run(action)
        withTimeout(20_000) { result.await() }
    }

    @Test fun switchesDisksAndChecksWhetherTheyFollow() = runBlocking {
        unraid.parityRunning = false
        assertTrue(run(ServerAction.SpinDisk("disk1", up = false)).failure is ApiFailure.SignInRequired)
        signIn()
        assertNull(run(ServerAction.SpinDisk("disk1", up = false)).failure)
        assertEquals("/webGui/include/ToggleState.php" to mapOf("device" to "Device", "name" to "disk1", "action" to "down"), web.changes.single())
        assertNull(run(ServerAction.SpinAllDisks(up = true)).failure)
        assertEquals("/webGui/include/ToggleState.php" to mapOf("device" to "up"), web.changes.last())
        assertTrue(web.asleep.isEmpty())
        web.ignoresChanges = true
        assertTrue(run(ServerAction.SpinDisk("disk1", up = false)).failure is ApiFailure.DiskStillAwake)
    }

    @Test fun startsTheMoverOnlyWhenUnraidWould() = runBlocking {
        signIn()
        assertTrue("Parität läuft", run(ServerAction.StartMover).failure is ApiFailure.MoverUnavailable)
        assertTrue(run(ServerAction.SpinAllDisks(up = false)).failure is ApiFailure.NotApplied)
        unraid.parityRunning = false
        unraid.arrayState = "STOPPED"
        assertTrue("Array steht", run(ServerAction.StartMover).failure is ApiFailure.MoverUnavailable)
        assertTrue(web.changes.isEmpty())
        unraid.arrayState = "STARTED"
        assertNull(run(ServerAction.StartMover).failure)
        assertEquals("/update.htm" to mapOf("cmdStartMover" to "Move"), web.changes.single())
        assertEquals(true, connection.web.moverRunning())
        assertTrue("läuft schon", run(ServerAction.StartMover).failure is ApiFailure.MoverUnavailable)
        assertEquals(1, web.changes.size)
    }

    @Test fun viewOnlyLeavesTheDrivesAlone() = runBlocking {
        unraid.parityRunning = false
        signIn()
        viewOnly = true
        listOf(ServerAction.StartMover, ServerAction.SpinAllDisks(up = false), ServerAction.SpinDisk("disk1", up = false)).forEach {
            assertNotNull(run(it).failure)
        }
        assertTrue(web.changes.isEmpty())
    }

    @Test fun readsSmartValuesWithoutWakingTheDisk() = runBlocking {
        signIn()
        val report = connection.web.smart("disk1", "sdb")
        assertEquals("/webGui/include/SmartInfo.php" to mapOf("cmd" to "attributes", "port" to "sdb", "name" to "disk1"), web.changes.first())
        assertEquals(listOf(true, "WDC WD40EFRX", "WD-1 & 2"), listOf(report.passed, report.model, report.serial))
        assertEquals(SmartAttribute(5, "Reallocated sector ct", "8", 100, 100, 10, SmartAttribute.Level.WARNING), report.attributes.first())
        web.changes.clear()
        assertTrue(connection.web.smart("disk2", "sdc").isEmpty)
        assertEquals("nach dem Modell fragt die App dann nicht", listOf("attributes"), web.changes.map { it.second["cmd"] })
        assertEquals(setOf("disk2"), web.asleep)
    }

    @Test fun understandsNvmeAndFailingDisks() {
        val nvme = parseSmart("<tr class='alert'><td>-</td><td>Temperature</td><td colspan='8'>84 Celsius</td></tr>", "")
        assertEquals(SmartAttribute(null, "Temperature", "84 Celsius", level = SmartAttribute.Level.CRITICAL), nvme.attributes.single())
        assertNull(nvme.passed)
        assertEquals(false, parseSmart("", "<tr><td>SMART overall-health:</td><td><span class='red-text'>FAILED</span></td></tr>").passed)
        assertNull(parseMoverRunning("<html>Seite ohne Mover</html>"))
    }

    @Test(timeout = 20_000) fun brokenPagesDoNotStallTheApp() {
        listOf("<tr>", "<tr><td>", "<", "<input ", "<input name=").forEach {
            assertTrue(parseSmart(it.repeat(50_000), it.repeat(50_000)).isEmpty)
            assertNull(parseMoverRunning(it.repeat(50_000)))
        }
        parseSmart("<tr>" + "<td>".repeat(50_000) + "</tr>", "<tr><td>" + "<".repeat(50_000) + "</td></tr>")
    }

    @Test fun acceptsOnlyRealCardAddresses() {
        assertEquals("1c:2d:3e:4f:5a:6b", MacAddress.parse(" 1C-2D-3E-4F-5A-6B ").toString())
        assertEquals("1c:2d:3e:4f:5a:6b", MacAddress.parse("1c2d3e4f5a6b").toString())
        listOf("", "1c:2d", "1c:2d-3e:4f:5a:6b", "00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff", "01:00:5e:00:00:01", "gg:2d:3e:4f:5a:6b").forEach { assertNull(it, MacAddress.parse(it)) }
    }

    @Test fun buildsThePacketThatWakesACard() {
        val packet = magicPacket(MacAddress.parse("1c:2d:3e:4f:5a:6b")!!)
        assertEquals(102, packet.size)
        assertTrue(packet.take(6).all { it == (-1).toByte() })
        assertArrayEquals(byteArrayOf(0x1c, 0x2d, 0x3e, 0x4f, 0x5a, 0x6b), packet.copyOfRange(96, 102))
        fun broadcast(address: String, prefix: Int) = broadcastOf(InetAddress.getByName(address) as Inet4Address, prefix)?.hostAddress
        assertEquals("192.168.1.255", broadcast("192.168.1.10", 24))
        assertEquals("10.0.7.255", broadcast("10.0.5.1", 21))
        assertEquals("192.168.1.127", broadcast("192.168.1.10", 25))
        assertNull(broadcast("192.168.1.10", 32))
    }

    @Test fun learnsTheAddressButNeverOverridesTheOwnChoice() = runBlocking {
        val file = File(folder.root, "servers.json")
        val store = AppStore(file, ReversingCipher).apply { load() }
        val server = Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key")
        store.saveServer(server, activate = true)
        val reported = MacAddress.parse("1c:2d:3e:4f:5a:6b")!!
        val own = MacAddress.parse("1c:2d:3e:4f:5a:6c")!!
        store.learnWake("1", listOf(reported))
        store.saveServer(server.copy(name = "Neu"))
        assertEquals(WakeSettings(listOf(reported)), AppStore(file, ReversingCipher).apply { load() }.data.value!!.wake["1"])
        store.learnWake("1", emptyList())
        assertEquals(listOf(reported), store.data.value!!.wake["1"]!!.addresses)
        store.setWake("1", WakeSettings(listOf(own), manual = true))
        store.learnWake("1", listOf(reported))
        assertEquals(listOf(own), store.data.value!!.wake["1"]!!.addresses)
    }

    @Test fun wakesAServerThatStoppedAnswering() = runBlocking {
        Dispatchers.setMain(Dispatchers.Unconfined)
        val woken = CopyOnWriteArrayList<List<MacAddress>>()
        var atHome = false
        val container = AppContainer(folder.root, ReversingCipher).apply { waker = io.github.phil1998n.raidboard.data.net.Waker { woken += it; atHome } }
        container.store.saveServer(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"), activate = true)
        val model = ServerViewModel(container)
        val watching = launch(Dispatchers.Default) { model.overview.collect {} }
        try {
            withTimeout(15_000) { model.app.first { it?.wake?.get("1")?.addresses?.size == 1 } }
            assertEquals("ein laufender Server braucht das nicht", WakeState.UNAVAILABLE, model.overview.value.wake)
            unraid.server.close()
            model.refresh()
            withTimeout(15_000) { model.overview.first { it.wake == WakeState.READY } }
            model.wake()
            withTimeout(15_000) { model.overview.first { it.wake == WakeState.NO_HOME_NETWORK } }
            atHome = true
            model.wake()
            withTimeout(15_000) { model.overview.first { it.wake == WakeState.WAITING } }
            assertEquals(listOf("1c:2d:3e:4f:5a:6b"), woken.last().map { it.toString() })
            container.store.setViewOnly(true)
            withTimeout(15_000) { model.overview.first { it.wake == WakeState.UNAVAILABLE } }
            model.wake()
            assertEquals(2, woken.size)
        } finally {
            watching.cancelAndJoin()
            model.viewModelScope.coroutineContext.job.cancelAndJoin()
            Dispatchers.resetMain()
        }
    }
}
