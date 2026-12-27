// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.os.Looper
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.net.foundServer
import io.github.phil1998n.raidboard.data.plugin.parseHistory
import io.github.phil1998n.raidboard.data.plugin.parsePluginAnswer
import io.github.phil1998n.raidboard.data.plugin.parsePluginStatus
import io.github.phil1998n.raidboard.data.plugin.toForm
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.ui.screens.plugin.rangeOf
import io.github.phil1998n.raidboard.ui.state.PluginViewModel
import java.net.InetAddress
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf

/** Das freiwillige Plugin: was die App daraus liest, was sie ihm schickt, und dass ohne Plugin alles beim Alten bleibt. */
@RunWith(AndroidJUnit4::class)
class PluginTest {
    private val unraid = FakeUnraid().apply { server.start() }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var viewOnly = false
    private val connection by lazy {
        ServerConnection(Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key"), scope, { viewOnly })
    }

    @After fun stop() {
        scope.cancel()
        unraid.close()
    }

    private suspend fun signIn() = connection.web.signIn(unraid.web.password, remember = false, allowUnencrypted = UnencryptedConsent(ServerAddress(unraid.url), 0))

    private fun install(time: Long = Instant.now().epochSecond, answer: String = """{"ok":true}""") {
        unraid.web.plugin = { answer }
        unraid.logFiles["raidboard.json"] = status(time)
    }

    private fun ready(line: String) = (parsePluginStatus(line) as PluginInfo.Ready).status

    @Test fun readsWhatThePluginWrites() {
        val status = ready(status(1798068487))
        assertEquals("2026.12.24a" to Instant.ofEpochSecond(1798068487), status.version to status.time)
        assertEquals(PluginFeatureState(PluginFeatureState.State.BLOCKED, "agents_off"), status.features[PluginFeature.PUSH])
        assertTrue(status.isOk(PluginFeature.SMART) && !status.isOk(PluginFeature.GPU))
        assertEquals(listOf(true, false), status.push!!.run { listOf(warnings, alerts) })
        assertEquals(PushDevice("aaaaaaaaaaaaaaaa", true, PushDevice.LastPush(Instant.ofEpochSecond(1798068000), "sent", 201)), status.push.devices.single())
        val disk = status.smartOf("disk1")!!.report
        assertEquals(true to Instant.ofEpochSecond(1798067410), disk.passed to disk.readAt)
        assertEquals(
            listOf("Reallocated Sector Ct" to SmartAttribute.Level.WARNING, "Power On Hours" to SmartAttribute.Level.NORMAL, "UDMA CRC Error Count" to SmartAttribute.Level.CRITICAL),
            disk.attributes.map { it.name to it.level },
        )
        val cache = status.smartOf("cache")!!.report.attributes.associate { it.name to it.level }
        assertEquals("hexadezimal gemeldet", SmartAttribute.Level.CRITICAL, cache["Critical warning"])
        assertEquals(SmartAttribute.Level.NORMAL, cache["Percentage used"])
        assertEquals(listOf("Beispiel"), status.updates!!.available.map { it.name })
        assertEquals(listOf(Fan("it8686 1", 900)), status.fans)
        assertEquals(Gpu("GeForce", false, 12.5, 1_000, 8_000, 51.0, 30, null, 42.1), status.gpus.single())
        val (good, bad) = status.zfs!!.pools
        assertTrue(good.healthy && good.lastScan == Instant.ofEpochSecond(1797000000) && good.scanPercent == null)
        assertTrue(!bad.healthy && bad.scanPercent == 26.5 && bad.lastScan == null && bad.errors == ZfsPool.Errors.DATA)
        assertEquals(ZoneId.of("Europe/Berlin"), status.schedule!!.zone)
        val (weekly, once) = status.schedule.plans
        assertEquals(setOf(DayOfWeek.MONDAY, DayOfWeek.WEDNESDAY) to LocalTime.of(4, 30), weekly.days to weekly.time)
        assertEquals(Plan.Outcome(Instant.ofEpochSecond(1798000000), Plan.Result.SKIPPED, "mover"), weekly.last)
        assertEquals(LocalDate.of(2026, 12, 25), once.date)
    }

    @Test fun damagedPartsDoNotTakeTheRestWithThem() {
        listOf(null, "", "Unsinn", "[]", "{}", """{"schema":"x"}""", """{"schema":1}""").forEach { assertEquals(PluginInfo.Unreadable, parsePluginStatus(it)) }
        assertEquals(PluginInfo.AppTooOld, parsePluginStatus("""{"schema":2,"time":1798068487}"""))
        val odd = ready(
            """{"schema":1,"time":1798068487,"interval":-5,"features":{"smart":{"state":"neu"},"fans":7},"push":[],"smart":{"a":1},"updates":"x",
                "fans":[{"name":"a"},7,{"name":"b","rpm":"800"}],"gpu":[null],"zfs":{"pools":[{"state":"ONLINE"}]},
                "schedule":{"zone":"Europe/Berlin","plans":[{"id":"1","action":"format_disk","time":"04:00"},{"id":"2","action":"reboot","time":"kaputt"}]}}""",
        )
        assertEquals(emptyMap<PluginFeature, Any>(), odd.features)
        assertEquals(300L, odd.intervalSeconds)
        assertEquals(listOf(Fan("b", 800)), odd.fans)
        assertEquals(emptyList<Plan>(), odd.schedule!!.plans)
        assertNull(ready("""{"schema":1,"time":1798068487,"schedule":{"zone":"Mond/Krater"}}""").schedule)
    }

    @Test fun historyKeepsItsGaps() {
        val history = parseHistory("""{"schema":1,"step":300,"start":1798000000,"series":{"cpu":[null,1.5,null,99],"temp:disk1":[null,null],"use:array":7}}""")!!
        assertEquals(mapOf("cpu" to listOf(null, 1.5, null, 99.0)), history.series)
        assertEquals(4 to Instant.ofEpochSecond(1798000900), history.length to history.timeAt(3))
        assertNull(parseHistory(null))
        assertNull(parseHistory("""{"schema":1,"step":0,"start":1798000000,"series":{}}"""))
        assertEquals(30.0..50.0, rangeOf(listOf(38.0)))
        assertEquals(20.0..70.0, rangeOf(listOf(31.0, 59.0)))
    }

    @Test fun changesUseTheFieldsOfThePlugin() {
        val plan = Plan("00000000000000a1", PlanAction.RESTART, "web", LocalTime.of(4, 5), setOf(DayOfWeek.SUNDAY, DayOfWeek.MONDAY))
        assertEquals(
            mapOf("action" to "plan_save", "id" to "00000000000000a1", "job" to "container_restart", "target" to "web", "time" to "04:05", "enabled" to "1", "days" to "1,7"),
            PluginCommand.SavePlan(plan).toForm(),
        )
        val once = plan.copy(action = PlanAction.SHUT_DOWN, target = "", days = emptySet(), date = LocalDate.of(2027, 1, 2))
        assertEquals("2027-01-02" to null, PluginCommand.SavePlan(once).toForm().let { it["date"] to it["days"] })
        assertEquals("0", PluginCommand.SavePlan(plan.copy(enabled = false)).toForm()["enabled"])
        assertEquals(
            mapOf("action" to "plan_skip", "id" to plan.id, "value" to "1", "next" to "1798428600"),
            PluginCommand.SkipPlan(plan.id, true, Instant.ofEpochSecond(1798428600)).toForm(),
        )
        assertEquals(mapOf("action" to "setting", "name" to "history", "value" to "0"), PluginCommand.Switch(PluginFeature.HISTORY, false).toForm())
        assertEquals("busy", assertThrows(ApiFailure.PluginRefused::class.java) { parsePluginAnswer("""{"ok":false,"error":"busy"}""") }.reason)
        assertThrows(ApiFailure.NotApplied::class.java) { parsePluginAnswer("<html>") }
    }

    @Test fun anOlderPluginAlsoKeepsAPlanSwitchedOff() = runBlocking {
        install()
        signIn()
        val plan = Plan("00000000000000a1", PlanAction.SHUT_DOWN, "", LocalTime.of(4, 5), setOf(DayOfWeek.SUNDAY), enabled = false)
        val changes = PluginViewModel(connection, null) {}
        changes.save(plan)
        shadowOf(Looper.getMainLooper()).idle()
        val result = async(Dispatchers.Default) { changes.results.first() }
        while (!result.isCompleted) { shadowOf(Looper.getMainLooper()).idle(); delay(10) }
        assertNull(result.await().failure)
        assertEquals(listOf("plan_save" to null, "plan_enable" to "0"), unraid.web.changes.map { it.second["action"] to it.second["value"] })
    }

    @Test fun aSingleDateIsOverOnlyAfterItsTime() {
        val zone = ZoneId.of("Europe/Berlin")
        val plan = Plan("00000000000000a1", PlanAction.STOP, "web", LocalTime.of(4, 0), date = LocalDate.of(2027, 1, 2), enabled = false)
        assertFalse(plan.isOver(zone, Instant.parse("2027-01-02T02:59:00Z")))
        assertTrue(plan.isOver(zone, Instant.parse("2027-01-02T03:00:00Z")))
        assertFalse(plan.copy(enabled = true).isOver(zone, Instant.parse("2027-01-03T03:00:00Z")))
        assertFalse(plan.copy(date = null, days = setOf(DayOfWeek.MONDAY)).isOver(zone, Instant.parse("2027-01-03T03:00:00Z")))
    }

    @Test fun withoutThePluginNothingElseIsAsked() = runBlocking {
        assertEquals(PluginInfo.Missing, connection.plugin())
        assertEquals(listOf("Probe", "Plugins"), unraid.operations.toList())
        signIn()
        assertEquals("WDC WD40EFRX", connection.smart("disk1", "sdb").model)
    }

    @Test fun smartValuesComeFromThePluginWithoutSigningIn() = runBlocking {
        install()
        assertTrue(connection.smart("disk1", "sdb").readAt != null)
        assertTrue(unraid.web.changes.isEmpty() && unraid.web.signIns.isEmpty())
        // Steht das Plugin still, zählt wieder Unraid selbst.
        install(time = Instant.now().epochSecond - 3600)
        assertTrue(runCatching { connection.smart("disk1", "sdb") }.exceptionOrNull() is ApiFailure.SignInRequired)
        signIn()
        assertNull(connection.smart("disk1", "sdb").readAt)
    }

    @Test fun aRemovedPluginIsNoticed() = runBlocking {
        install()
        assertTrue(connection.plugin() is PluginInfo.Ready)
        unraid.logFiles.clear()
        unraid.web.plugin = null
        assertEquals(PluginInfo.Unreadable, connection.plugin())
        assertEquals(PluginInfo.Missing, connection.plugin())
    }

    @Test fun changesNeedRootAndCarryTheToken() = runBlocking {
        install()
        val change = PluginCommand.RemovePlan("00000000000000a1")
        assertTrue(runCatching { connection.web.plugin(change) }.exceptionOrNull() is ApiFailure.SignInRequired)
        signIn()
        connection.web.plugin(change)
        val (path, fields) = unraid.web.changes.single()
        assertEquals("/plugins/raidboard/include/action.php", path)
        assertEquals(mapOf("action" to "plan_remove", "id" to "00000000000000a1", "raidboard_token" to unraid.web.token), fields)
        unraid.web.plugin = { """{"ok":false,"error":"past"}""" }
        assertEquals("past", (runCatching { connection.web.plugin(change) }.exceptionOrNull() as ApiFailure.PluginRefused).reason)
        unraid.web.plugin = null
        assertEquals("missing", (runCatching { connection.web.plugin(change) }.exceptionOrNull() as ApiFailure.PluginRefused).reason)
        val sent = unraid.web.changes.size
        viewOnly = true
        assertTrue(runCatching { connection.web.plugin(change) }.isFailure)
        assertEquals(sent, unraid.web.changes.size)
    }

    @Test fun plansWithOddOrRepeatedIdsAreLeftOut() {
        fun plan(id: String, time: String = "04:00") = """{"id":"$id","action":"container_stop","target":"web","time":"$time","days":[1],"enabled":true}"""
        val ids = listOf("header", "add", "", "00000000000000A1", "00000000000000a1", "00000000000000a1", "00000000000000a10", "00000000000000a2")
        val info = parsePluginStatus("""{"schema":1,"time":1798068000,"schedule":{"zone":"Europe/Berlin","plans":[${ids.joinToString(",") { plan(it) }}]}}""")
        assertEquals(listOf("00000000000000a1", "00000000000000a2"), (info as PluginInfo.Ready).status.schedule!!.plans.map { it.id })
    }

    @Test fun onlyServersOfTheHomeNetworkAreSuggested() {
        fun found(address: String, port: Int = 443, name: String = "Tower") = foundServer(name, InetAddress.getByName(address), port, https = true)?.address
        assertEquals("https://192.168.1.10", found("192.168.1.10"))
        assertEquals("https://10.0.0.2:8443", found("10.0.0.2", 8443))
        listOf("8.8.8.8", "127.0.0.1", "169.254.1.1", "224.0.0.1", "fe80::1", "0.0.0.0").forEach { assertNull(it, found(it)) }
        assertNull(found("192.168.1.10", 0))
        assertEquals("Tower", foundServer("Tow\u202Eer\n", InetAddress.getByName("192.168.1.10"), 80, https = false)!!.name)
    }

    companion object {
        /** Aufbau wie vom Plugin 2026.12.24a auf einem nachgestellten Unraid 7.4.1 geschrieben. */
        fun status(time: Long) = """{"schema":1,"version":"2026.12.24a","unraid":"7.4.1","time":$time,"interval":300,"features":{"push":{"state":"blocked","reason":"agents_off"},"smart":{"state":"ok"},"updates":{"state":"ok"},"discovery":{"state":"off"},"fans":{"state":"ok"},"gpu":{"state":"unavailable","reason":"no_gpu"},"zfs":{"state":"ok"},"history":{"state":"ok"},"schedule":{"state":"ok"}},"push":{"key":"BM96","levels":{"normal":false,"warning":true,"alert":false},"devices":[{"id":"aaaaaaaaaaaaaaaa","state":"active","last":{"time":1798068000,"outcome":"sent","status":201}}]},"smart":[{"name":"disk1","asleep":true,"health":"ok","attributes":[{"id":5,"name":"Reallocated_Sector_Ct","value":100,"worst":100,"threshold":10,"failed":null,"raw":"3"},{"id":9,"name":"Power_On_Hours","value":95,"worst":95,"threshold":0,"failed":null,"raw":"4893"},{"id":199,"name":"UDMA_CRC_Error_Count","value":200,"worst":200,"threshold":null,"failed":"now","raw":"18446744073709551615"}],"nvme":null,"time":1798067410},{"name":"cache","asleep":false,"health":"ok","attributes":[],"nvme":{"criticalWarning":"0x04","availableSpare":"100","availableSpareThreshold":"10","percentageUsed":"4","dataUnitsRead":"51234567"},"time":1798067410}],"updates":{"checked":1798060000,"plugins":[{"name":"raidboard","installed":"2026.12.24a","available":null},{"name":"Beispiel","installed":"1","available":"2"}]},"fans":[{"name":"it8686 1","rpm":900}],"gpu":[{"name":"GeForce","asleep":false,"load":12.5,"memoryUsed":1000,"memoryTotal":8000,"temperature":51,"fanPercent":30,"fanRpm":null,"power":42.1}],"zfs":{"pools":[{"name":"cache","state":"ONLINE","size":1000,"used":400,"free":600,"fragmentation":7,"scan":{"type":"scrub","state":"done","percent":null,"errors":0,"time":1797000000},"faulty":0,"errors":"none"},{"name":"tank","state":"DEGRADED","size":null,"used":null,"free":null,"fragmentation":null,"scan":{"type":"resilver","state":"running","percent":26.5,"errors":null,"time":1797000000},"faulty":1,"errors":"data"}],"cache":{"size":4294967296,"max":8589934592,"hitPercent":90}},"schedule":{"zone":"Europe/Berlin","plans":[{"id":"00000000000000a1","action":"container_restart","target":"web","time":"04:30","days":[1,3],"date":null,"enabled":true,"next":1798428600,"skipped":false,"last":{"time":1798000000,"outcome":"skipped","reason":"mover"}},{"id":"00000000000000a2","action":"container_stop","target":"web","time":"23:00","days":null,"date":"2026-12-25","enabled":true,"next":1798236000,"skipped":false,"last":null}]}}"""
    }
}
