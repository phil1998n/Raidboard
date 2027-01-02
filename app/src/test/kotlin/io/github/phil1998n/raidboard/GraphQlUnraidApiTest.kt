// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.domain.*
import java.net.ServerSocket
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import mockwebserver3.MockResponse
import mockwebserver3.SocketEffect
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

inline fun <reified T : ApiFailure> assertFails(crossinline block: suspend () -> Any?): T {
    val error = runCatching { runBlocking { block() } }.exceptionOrNull()
    assertTrue("expected ${T::class.simpleName}, got $error", error is T)
    return error as T
}

@RunWith(AndroidJUnit4::class)
class GraphQlUnraidApiTest {
    private lateinit var unraid: FakeUnraid
    private lateinit var api: GraphQlUnraidApi

    @Before fun start() {
        unraid = FakeUnraid()
        unraid.server.start()
        api = api(ServerAddress(unraid.url))
    }

    @After fun stop() {
        api.close()
        unraid.close()
    }

    private fun api(local: ServerAddress, remote: ServerAddress? = null, key: String? = "secret-key") =
        GraphQlUnraidApi(Server("s", "Tower", local, remote, key))

    private fun closedPort() = ServerSocket(0).use { it.localPort }

    @Test fun readsSystemAndBigNumbersInBothSpellings() = runBlocking {
        val system = api.system()
        assertEquals("Tower", system.hostname)
        assertEquals(68_719_476_736, system.memoryTotalBytes)
        assertEquals(34_359_738_368, system.memoryAvailableBytes)
        assertNotNull(system.bootedAt)
    }

    @Test fun mapsStorageWithoutInventingValues() = runBlocking {
        val storage = api.storage()
        assertEquals(4_096_000L, storage.totalBytes)
        assertEquals("leere Einschübe fallen weg", listOf("disk1", "disk2"), storage.disks.map { it.name })
        val sleeping = storage.disks[1]
        assertEquals(false, sleeping.spinning)
        assertNull(sleeping.temperatureCelsius)
        assertEquals(ParityStatus.Phase.RUNNING, storage.parity.phase)
        assertEquals(41, storage.parity.progressPercent)
    }

    @Test fun storageWorksWithoutTemperatureLimits() = runBlocking {
        assertEquals(45, api.storage().disks[0].warnTemperatureCelsius)
        unraid.answers["TemperatureLimits"] = { FakeUnraid.error("Forbidden resource", "FORBIDDEN") }
        val limited = api(ServerAddress(unraid.url))
        assertNull(limited.storage().disks[0].warnTemperatureCelsius)
    }

    @Test fun followsContainerStats() = runBlocking {
        val (id, stats) = withTimeout(10_000) { api.containerStats().first() }
        assertEquals(7.5, stats.cpuPercent, 0.0)
        assertEquals(1_610_612_736L, stats.memoryBytes)
        val container = api.containers().first { it.name == "web" }
        assertEquals("Steuerzeichen vor der ersten Kennung fallen weg", "server:c1", id)
        val map = ContainerStatsMap() + (id to stats)
        assertEquals(stats, map[container])
        assertNull("gestoppt heißt keine Werte", map[container.copy(state = ContainerState.STOPPED)])
    }

    @Test fun saysWhenTheServerSendsNoStats() {
        unraid.silentStats = true
        val impatient = GraphQlUnraidApi(Server("s", "T", ServerAddress(unraid.url), apiKey = "secret-key"), statsTimeout = 500.milliseconds)
        assertFails<ApiFailure.NoStats> { impatient.containerStats().first() }
        impatient.close()
    }

    @Test fun storageNeverUsesTheDisksQuery() {
        runBlocking { api.storage() }
        assertEquals(listOf("Probe", "Array", "TemperatureLimits"), unraid.operations)
    }

    @Test fun skipsTemperaturesWhereTheyWouldWakeDisks() = runBlocking {
        unraid.answers["Identity"] = {
            FakeUnraid.data("""{"info":{"id":"i","os":{"id":"o","hostname":"T"},"versions":{"id":"v","core":{"unraid":"7.2","api":"4.37.5"}}}}""")
        }
        assertNull(api.temperatures())
        assertFalse("Temperatures" in unraid.operations)
    }

    @Test fun readsTemperaturesOnNewerVersions() = runBlocking {
        assertEquals(40.0, api.temperatures()!!.single().celsius, 0.01)
    }

    /** Sensoren eines echten Servers: Der Chip liefert auch Spannungen, Lüfter und Leistung in "Grad". */
    @Test fun keepsOnlyRealTemperatures() = runBlocking {
        val sensors = listOf(
            Triple("amdgpu-pci-0400:vddgfx:in0_input", "CUSTOM", 1.0),
            Triple("amdgpu-pci-0400:edge:temp1_input", "GPU", 47.0),
            Triple("amdgpu-pci-0400:PPT:power1_input", "GPU", 15.0),
            Triple("nvme-pci-0100:Composite:temp1_input", "NVME", 40.0),
            Triple("nvme-pci-0100:Sensor 1:temp2_input", "NVME", 61.0),
            Triple("it8613-isa-0a30:in0:in0_input", "CUSTOM", 1.0),
            Triple("it8613-isa-0a30:Vbat:in8_input", "CUSTOM", 3.0),
            Triple("it8613-isa-0a30:fan2:fan2_input", "CUSTOM", 1061.0),
            Triple("it8613-isa-0a30:temp1:temp1_input", "CUSTOM", 25.0),
            Triple("it8613-isa-0a30:temp3:temp3_input", "CUSTOM", -9.0),
            Triple("k10temp-pci-00c3:CPU Temp:temp1_input", "CUSTOM", 50.0),
            Triple("disk:abc", "NVME", 40.0),
        ).joinToString(",") { (id, type, value) ->
            val name = id.split(":").take(2).joinToString(" ")
            """{"id":"$id","name":"$name","type":"$type","current":{"value":$value,"unit":"CELSIUS","status":"NORMAL"}}"""
        }
        unraid.answers["Temperatures"] = { FakeUnraid.data("""{"metrics":{"id":"m","temperature":{"id":"t","sensors":[$sensors]}}}""") }
        val byKind = api.temperatures()!!.groupBy({ it.kind }, { it.celsius })
        assertEquals(
            mapOf(
                TemperatureReading.Kind.GPU to listOf(47.0),
                TemperatureReading.Kind.DRIVE to listOf(40.0, 61.0, 40.0),
                TemperatureReading.Kind.BOARD to listOf(25.0),
                TemperatureReading.Kind.CPU to listOf(50.0),
            ),
            byKind,
        )
    }

    /** Leer und verweigert sind zweierlei: Nur das eine heißt, dass der Container nichts schreibt. */
    @Test fun tellsEmptyLogsFromForbiddenOnes() {
        unraid.answers["ContainerLogs"] = { FakeUnraid.data("""{"docker":{"id":"d","logs":{"containerId":"c1","lines":[]}}}""") }
        assertEquals(emptyList<LogLine>(), runBlocking { api.containerLogs("c1", 10) })
        unraid.answers["ContainerLogs"] = { FakeUnraid.error("Forbidden resource", "FORBIDDEN", """{"docker":null}""") }
        assertFails<ApiFailure.MissingPermission> { api.containerLogs("c1", 10) }
    }

    @Test fun sortsContainersAndDropsUnsafeLinks() = runBlocking {
        val containers = api.containers()
        assertEquals(listOf("Alpha", "web"), containers.map { it.name })
        assertNull(containers[1].webUiUrl)
        assertEquals(listOf("8080 → 80/tcp"), containers[1].ports)
    }

    @Test fun readsTheSpaceContainersNeed() = runBlocking {
        unraid.answers["ContainerSizes"] = { FakeUnraid.data("""{"docker":{"id":"d","containers":[{"id":"c1","sizeRootFs":"1500000000","sizeRw":20,"sizeLog":600000000},{"id":"c2","sizeRootFs":null,"sizeRw":null,"sizeLog":null}]}}""") }
        val sizes = api.containerSizes()
        assertEquals(ContainerSize(1_500_000_000, 20, 600_000_000), sizes["c1"])
        assertTrue(sizes.getValue("c1").isLogLarge)
        assertEquals(ContainerSize.NONE, sizes["c2"])
        unraid.answers["ContainerSizes"] = {
            FakeUnraid.json("""{"errors":[{"message":"Cannot query field \"sizeRw\"","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}""", status = 400)
        }
        assertFails<ApiFailure.Unsupported> { api.containerSizes() }
        assertTrue("die Liste fragt nie danach", api.containers().isNotEmpty() && unraid.operations.count { it == "ContainerSizes" } == 2)
    }

    @Test fun fallsBackToBasicContainersOnOldApi() = runBlocking {
        unraid.answers["Containers"] = {
            FakeUnraid.json(
                """{"errors":[{"message":"Cannot query field \"webUiUrl\"","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}""",
                status = 400,
            )
        }
        unraid.answers["ContainersBasic"] = {
            FakeUnraid.data("""{"docker":{"id":"d","containers":[{"id":"c","names":["/a"],"image":"i","state":"RUNNING","status":"Up","autoStart":true,"ports":[]}]}}""")
        }
        assertEquals("a", api.containers().single().name)
    }

    @Test fun reportsDockerServiceErrorInsteadOfAnEmptyList() {
        unraid.answers["Containers"] = { FakeUnraid.error("Docker is not running", "INTERNAL_SERVER_ERROR", """{"docker":null}""") }
        assertEquals("Docker is not running", assertFails<ApiFailure.ServerError> { api.containers() }.detail)
    }

    @Test fun distinguishesKeyPermissionAndForeignServers() {
        assertFails<ApiFailure.KeyRejected> { api(ServerAddress(unraid.url), key = "wrong").system() }
        unraid.answers["System"] = { FakeUnraid.error("Forbidden resource", "FORBIDDEN") }
        assertFails<ApiFailure.MissingPermission> { api.system() }
        unraid.answers["System"] = { MockResponse.Builder().body("<html>router</html>").build() }
        assertFails<ApiFailure.NotUnraid> { api.system() }
        unraid.answers["System"] = { MockResponse.Builder().code(429).build() }
        assertFails<ApiFailure.RateLimited> { api.system() }
        assertFails<ApiFailure.KeyUnreadable> { api(ServerAddress(unraid.url), key = null).system() }
    }

    @Test fun neverSendsTheKeyToARedirectTarget() {
        FakeUnraid().use { other ->
            other.server.start()
            unraid.answers["System"] = {
                MockResponse.Builder().code(302).addHeader("Location", "${other.url}/graphql").build()
            }
            assertEquals(other.url, assertFails<ApiFailure.Redirected> { api.system() }.target)
            assertTrue(other.keysSeen.isEmpty())
        }
    }

    @Test fun usesTheRemoteAddressWhenTheLocalOneIsGone() = runBlocking {
        val away = api(ServerAddress("http://127.0.0.1:${closedPort()}"), ServerAddress(unraid.url))
        assertEquals("Tower", away.system().hostname)
    }

    @Test fun usesTheRemoteAddressWhenAForeignDeviceAnswersLocally() = runBlocking {
        FakeUnraid().use { router ->
            router.server.start()
            router.answers["System"] = { MockResponse.Builder().body("<html>").build() }
            assertEquals("Tower", api(ServerAddress(router.url), ServerAddress(unraid.url)).system().hostname)
        }
    }

    @Test fun reportsUnreachable() {
        assertFails<ApiFailure.Unreachable> { api(ServerAddress("http://127.0.0.1:${closedPort()}")).system() }
    }

    @Test fun stopsAndStartsTheArray() = runBlocking {
        api.run(ServerAction.StopArray)
        assertEquals(ArrayState.STOPPED, api.storage().state)
        api.run(ServerAction.StartArray())
        assertEquals(ArrayState.STARTED, api.storage().state)
    }

    @Test fun sendsAnActionOnlyOnceWhenTheConnectionDrops() {
        unraid.answers["ContainerRestart"] = {
            MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build()
        }
        val restart = ServerAction.ContainerAction("c1", "web", ServerAction.ContainerAction.Kind.RESTART)
        assertFails<ApiFailure.OutcomeUnknown> { api.run(restart) }
        assertEquals(1, unraid.operations.count { it == "ContainerRestart" })
    }

    @Test fun treatsARefusedVmActionAsFailure() {
        assertFails<ApiFailure.ServerError> { api.run(ServerAction.VmAction("vm1", "HA", ServerAction.VmAction.Kind.STOP)) }
    }

    private suspend fun ServerConnection.runAndWait(action: ServerAction, scope: CoroutineScope): ApiFailure? {
        val result = scope.async(Dispatchers.Unconfined) { results.first() }
        run(action)
        return result.await().failure
    }

    @Test fun aReadOnlyKeyNeverTriggersAnAction() = runBlocking {
        val connection = ServerConnection(Server("s", "T", ServerAddress(unraid.url), apiKey = "secret-key"), this, api = api)
        connection.refreshPermissions()
        assertTrue(connection.runAndWait(ServerAction.StopArray, this) is ApiFailure.MissingPermission)
        assertFalse("SetArrayState" in unraid.operations)
    }

    @Test fun viewOnlyBlocksActionsEvenForAdmins() = runBlocking {
        unraid.roles = """["ADMIN"]"""
        var viewOnly = true
        val connection =
            ServerConnection(Server("s", "T", ServerAddress(unraid.url), apiKey = "secret-key"), this, { viewOnly }, api = api)
        connection.refreshPermissions()
        assertTrue(connection.runAndWait(ServerAction.StopArray, this) is ApiFailure.MissingPermission)
        viewOnly = false
        assertNull(connection.runAndWait(ServerAction.StopArray, this))
        assertEquals("STOPPED", unraid.arrayState)
    }

    @Test fun aDoubleTapSendsOneAction() = runBlocking {
        unraid.permissions = """[{"resource":"DOCKER","actions":["UPDATE_ANY"]}]"""
        val connection = ServerConnection(Server("s", "T", ServerAddress(unraid.url), apiKey = "secret-key"), this, api = api)
        connection.refreshPermissions()
        assertEquals(setOf(Area.DOCKER), connection.permissions.value!!.canUpdate)
        val restart = ServerAction.ContainerAction("c1", "web", ServerAction.ContainerAction.Kind.RESTART)
        val result = async(Dispatchers.Unconfined) { connection.results.first() }
        connection.run(restart)
        connection.run(restart)
        assertNull(result.await().failure)
        yield()
        assertEquals(1, unraid.operations.count { it == "ContainerRestart" })
    }

    /** Der API-Schlüssel sagt über den Neustart nichts aus. Es zählt nur die Anmeldung als root. */
    @Test fun restartNeedsTheRootSignInAndGoesOutOnce() = runBlocking {
        var viewOnly = false
        val connection =
            ServerConnection(Server("s", "T", ServerAddress(unraid.url), apiKey = "secret-key"), this, { viewOnly }, api = api)
        assertTrue(connection.runAndWait(ServerAction.RestartServer, this) is ApiFailure.SignInRequired)
        connection.web.signIn(unraid.web.password, remember = false, allowUnencrypted = UnencryptedConsent(ServerAddress(unraid.url), 0))
        viewOnly = true
        assertTrue(connection.runAndWait(ServerAction.ShutDownServer, this) is ApiFailure.MissingPermission)
        assertEquals(0, unraid.web.changes.size)
        viewOnly = false
        assertNull(connection.runAndWait(ServerAction.RestartServer, this))
        assertEquals(listOf("/webGui/include/Boot.php" to mapOf("cmd" to "reboot")), unraid.web.changes.toList())
    }
}
