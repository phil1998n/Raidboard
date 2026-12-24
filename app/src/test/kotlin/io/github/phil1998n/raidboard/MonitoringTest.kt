// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.ActionResult
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.api.parseParitySpeed
import io.github.phil1998n.raidboard.data.api.withRates
import io.github.phil1998n.raidboard.data.web.parseNut
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.domain.ServerAction.ContainerAction.Kind
import java.time.Instant
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Netzwerk, USV, Paritätsverlauf, verschlüsseltes Array und Sammelaktionen. */
@RunWith(AndroidJUnit4::class)
class MonitoringTest {
    private val unraid = FakeUnraid()
    private lateinit var server: Server
    private lateinit var api: GraphQlUnraidApi

    @Before fun start() {
        unraid.server.start()
        server = Server("1", "Tower", ServerAddress(unraid.url), apiKey = "secret-key")
        api = GraphQlUnraidApi(server)
    }

    @After fun stop() {
        api.close()
        unraid.close()
    }

    @Test fun networkShowsOnlyTheServersOwnInterfaces() = runBlocking {
        val all = api.network()
        assertEquals(listOf("br0", "eth0"), all.map { it.name })
        assertEquals("192.168.1.10", all[0].address)
        assertNull("Brücken haben kein eigenes Tempo", all[0].megabitsPerSecond)
        assertEquals(2500, all[1].megabitsPerSecond)
        assertNull(all[1].address)
        assertNull("ohne zweiten Messwert keine Rate", all[0].receivingPerSecond)
    }

    @Test fun ratesNeedTwoPlausibleReadings() {
        fun reading(bytes: Long, second: Long) = listOf(NetworkInterface("eth0", null, true, null, bytes, bytes / 2, Instant.ofEpochSecond(second)))
        fun rate(old: List<NetworkInterface>?, new: List<NetworkInterface>) = new.withRates(old).single().receivingPerSecond
        assertEquals(500L, rate(reading(1000, 10), reading(6000, 20)))
        assertNull(rate(null, reading(1000, 10)))
        assertNull("Zähler zurückgesetzt", rate(reading(6000, 10), reading(1000, 20)))
        assertNull("lange Pause", rate(reading(1000, 10), reading(6000, 100)))
        assertNull("derselbe Messwert", rate(reading(1000, 10), reading(1000, 10)))
    }

    private fun ups(status: String, charge: Int = 80) {
        unraid.answers["Ups"] = {
            FakeUnraid.data(
                """{"upsDevices":[{"id":"u","name":"Eaton","status":"$status","battery":{"chargeLevel":$charge,"estimatedRuntime":600},"power":{"loadPercentage":20,"currentPower":88.6}}]}""",
            )
        }
    }

    @Test fun upsStatesFollowTheWordsOfApcupsd() = runBlocking {
        assertNull("keine USV", api.ups())
        mapOf(
            "ONLINE" to UpsStatus.State.ONLINE, "ONBATT" to UpsStatus.State.ON_BATTERY, "ONBATT LOWBATT" to UpsStatus.State.LOW_BATTERY,
            "ONLINE REPLACEBATT" to UpsStatus.State.REPLACE_BATTERY, "Boosting" to UpsStatus.State.UNKNOWN,
        ).forEach { (text, state) ->
            ups(text)
            val status = api.ups()!!
            assertEquals(text, state, status.state)
            assertEquals(80, status.chargePercent)
            assertEquals(89, status.watts)
        }
        ups("COMMLOST", charge = 100)
        val lost = api.ups()!!
        assertEquals(UpsStatus.State.DISCONNECTED, lost.state)
        assertEquals("erfundene Werte bleiben weg", listOf(null, null, null, null), listOf(lost.chargePercent, lost.runtimeSeconds, lost.loadPercent, lost.watts))
    }

    private val nut = """
        battery.charge: 97
        battery.runtime: 1830
        device.mfr: EATON
        device.model: Ellipse PRO 850
        ups.load: 20
        ups.realpower.nominal: 510
        ups.status: OL CHRG
    """.trimIndent()

    private fun connection(viewOnly: Boolean = false) =
        ServerConnection(server, kotlinx.coroutines.CoroutineScope(Dispatchers.Default), { viewOnly }, api = api)

    @Test fun aUpsAtTheNutPluginComesFromTheWebInterface() = runBlocking {
        unraid.answers["Ups"] = { FakeUnraid.error("Failed to get UPS data", "INTERNAL_SERVER_ERROR") }
        unraid.web.nut = nut
        val connection = connection()
        unraid.answers["Plugins"] = { FakeUnraid.error("kaputt", "INTERNAL_SERVER_ERROR") }
        assertNull("ein Fehler gilt nur für diesen Abruf", connection.ups())
        unraid.answers.remove("Plugins")
        assertTrue("sagt, was fehlt", runCatching { connection.ups() }.exceptionOrNull() is ApiFailure.SignInRequired)
        connection.web.signIn(unraid.web.password, remember = false, allowUnencrypted = UnencryptedConsent(server.local, 0))
        assertEquals(UpsStatus("EATON Ellipse PRO 850", UpsStatus.State.ONLINE, "OL CHRG", 97, 1830, 20, 102), connection.ups())
        unraid.web.nut = ""
        assertEquals("NUT läuft, die USV antwortet nicht", UpsStatus.State.DISCONNECTED, connection.ups()!!.state)
        unraid.web.nut = """{"success":{"response":"<tr><td>-</td></tr>"}}"""
        assertNull("NUT läuft nicht", connection.ups())
        assertEquals(emptyList<Any>(), unraid.web.changes.toList())
    }

    @Test fun withoutTheNutPluginNobodyIsAskedToSignIn() = runBlocking {
        assertNull(connection().ups())
        unraid.web.nut = nut
        assertNull("nur ansehen", connection(viewOnly = true).ups())
        assertEquals(emptyList<String>(), unraid.web.signIns.toList())
    }

    @Test fun nutFlagsBecomeStates() {
        mapOf(
            "OL" to UpsStatus.State.ONLINE, "OB DISCHRG" to UpsStatus.State.ON_BATTERY, "OB LB" to UpsStatus.State.LOW_BATTERY,
            "FSD OL" to UpsStatus.State.LOW_BATTERY, "OL RB" to UpsStatus.State.REPLACE_BATTERY, "OFF" to UpsStatus.State.UNKNOWN,
        ).forEach { (flags, state) -> assertEquals(flags, state, parseNut("ups.status: $flags")!!.state) }
        val bare = parseNut("ups.status: OL")!!
        assertEquals("nichts erfunden", listOf(null, null, null, null), listOf(bare.chargePercent, bare.runtimeSeconds, bare.loadPercent, bare.watts))
    }

    @Test fun parityHistoryReadsBothSpeedFormats() = runBlocking {
        val runs = api.parityHistory()
        assertEquals(2, runs.size)
        assertEquals(138_900_000L, runs[0].bytesPerSecond)
        assertEquals(150_000_000L, runs[1].bytesPerSecond)
        assertEquals(listOf(ParityStatus.Phase.COMPLETED, ParityStatus.Phase.CANCELLED), runs.map { it.phase })
        assertEquals(2, runs[1].errors)
        assertNull(parseParitySpeed("Unavailable"))
        assertNull(parseParitySpeed("0"))
    }

    @Test fun aServerWithoutParityHistoryHasAnEmptyOne() = runBlocking {
        unraid.answers["ParityHistory"] = { FakeUnraid.error("Parity history file not found: /boot/config/parity-checks.log", "INTERNAL_SERVER_ERROR") }
        assertEquals(emptyList<ParityRun>(), api.parityHistory())
    }

    private suspend fun run(action: ServerAction): ActionResult {
        val connection = ServerConnection(server, kotlinx.coroutines.CoroutineScope(Dispatchers.Default), api = api, arrayCheckInterval = 1.milliseconds)
        unraid.roles = """["ADMIN"]"""
        connection.refreshPermissions()
        return kotlinx.coroutines.coroutineScope {
            val result = async(start = CoroutineStart.UNDISPATCHED) { withTimeout(10_000) { connection.results.first() } }
            connection.run(action)
            result.await()
        }
    }

    @Test fun theArrayPasswordStartsTheArrayAndStaysOutOfTexts() = runBlocking {
        unraid.arrayPassword = "geheim"
        unraid.arrayState = "STOPPED"
        assertTrue(api.storage().disks.first().isEncrypted)
        val action = ServerAction.StartArray("geheim", allowUnencrypted = UnencryptedConsent(server.local, 0))
        assertFalse("geheim" in action.toString())
        val result = run(action)
        assertNull(result.failure)
        assertEquals("STARTED", unraid.arrayState)
        assertFalse("geheim" in result.toString())
    }

    @Test fun aWrongArrayPasswordIsNamedInsteadOfDone() = runBlocking {
        unraid.arrayPassword = "geheim"
        unraid.arrayState = "STOPPED"
        assertTrue(run(ServerAction.StartArray("falsch", allowUnencrypted = UnencryptedConsent(server.local, 0))).failure is ApiFailure.ArrayStillStopped)
        assertEquals("nie von selbst noch einmal", 1, unraid.operations.count { it == "StartEncryptedArray" })
    }

    @Test fun theArrayPasswordNeedsConsentOverHttp() = runBlocking {
        unraid.arrayPassword = "geheim"
        unraid.arrayState = "STOPPED"
        assertNotNull(run(ServerAction.StartArray("geheim")).failure)
        assertFalse("StartEncryptedArray" in unraid.operations)
        assertFalse("auch nicht ohne Passwort", "SetArrayState" in unraid.operations)
    }

    private fun batch(vararg ids: String, kind: Kind = Kind.RESTART) = ServerAction.ContainerBatch(kind, ids.map { ServerAction.ContainerAction(it, it, kind) })

    @Test fun aBatchNamesWhatFailedAndGoesOn() = runBlocking {
        var calls = 0
        unraid.answers["ContainerRestart"] = {
            if (++calls == 2) FakeUnraid.error("kaputt", "INTERNAL_SERVER_ERROR") else FakeUnraid.data("""{"docker":{"restart":{"id":"c1"}}}""")
        }
        val batch = run(batch("a", "b", "c")).batch!!
        assertEquals(3, calls)
        assertEquals(2, batch.done)
        assertEquals(listOf("b"), batch.failed)
        assertTrue(batch.failure is ApiFailure.ServerError)
    }

    @Test fun updatingAllAndSingleActionsNeverOverlap() = runBlocking {
        val gate = java.util.concurrent.CountDownLatch(1)
        val updateAll = ServerAction.UpdateAllContainers
        val single = ServerAction.ContainerAction("c1", "web", Kind.RESTART)
        unraid.answers["ContainerUpdateAll"] = { gate.await(10, java.util.concurrent.TimeUnit.SECONDS); FakeUnraid.data("""{"docker":{"updateAllContainers":[]}}""") }
        unraid.answers["ContainerRestart"] = { FakeUnraid.data("""{"docker":{"restart":{"id":"c1"}}}""") }
        unraid.roles = """["ADMIN"]"""
        val connection = connection()
        connection.refreshPermissions()
        connection.run(updateAll)
        connection.run(single)
        connection.run(batch("c1", "c2"))
        assertEquals(setOf(updateAll.target), connection.running.value)
        gate.countDown()
        withTimeout(10_000) { connection.running.first { it.isEmpty() } }
        assertFalse("ContainerRestart" in unraid.operations)
        assertNull(run(single).failure)
        assertTrue("ContainerRestart" in unraid.operations)
        // Umgekehrt wartet „Alle aktualisieren“, bis einzelne und mehrere fertig sind.
        assertTrue(updateAll.isBlockedBy(setOf(single.target)) && updateAll.isBlockedBy(setOf(batch("a").target)))
        assertFalse(updateAll.isBlockedBy(setOf("vm:1", ServerAction.CheckForUpdates.target)))
        assertFalse(single.isBlockedBy(setOf("container:c2")))
    }

    @Test fun aBatchStopsWhenTheKeyIsRejected() = runBlocking {
        var calls = 0
        unraid.answers["ContainerRestart"] = { calls++; FakeUnraid.error("Invalid key", "UNAUTHENTICATED") }
        val batch = run(batch("a", "b", "c")).batch!!
        assertEquals(1, calls)
        assertEquals(0, batch.done)
        assertEquals(listOf("a", "b", "c"), batch.failed)
    }

    @Test fun aBatchTakesOnlyContainersItCanChange() = runBlocking {
        val all = api.containers()
        assertEquals(listOf("web"), ServerAction.ContainerBatch.of(Kind.STOP, all).containers.map { it.name })
        assertEquals(listOf("Alpha"), ServerAction.ContainerBatch.of(Kind.START, all).containers.map { it.name })
        assertEquals("unbekannt ist kein Update", listOf("web"), ServerAction.ContainerBatch.of(Kind.UPDATE, all).containers.map { it.name })
        assertFalse(ServerAction.ContainerBatch.of(Kind.START, all).needsConfirmation)
        assertTrue(ServerAction.ContainerBatch.of(Kind.STOP, all).needsConfirmation)
    }
}
