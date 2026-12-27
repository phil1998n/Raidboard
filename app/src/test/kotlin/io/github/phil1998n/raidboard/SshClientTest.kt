// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import io.github.phil1998n.raidboard.data.ssh.SshAccess
import io.github.phil1998n.raidboard.data.ssh.SshClient
import io.github.phil1998n.raidboard.data.ssh.SshKeys
import io.github.phil1998n.raidboard.data.ssh.SshLogin
import io.github.phil1998n.raidboard.data.ssh.SshSettingsStore
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.SshFailure
import io.github.phil1998n.raidboard.domain.SshSettings
import io.github.phil1998n.raidboard.domain.TerminalLogin
import io.github.phil1998n.raidboard.domain.TerminalTarget
import io.github.phil1998n.raidboard.ui.screens.admin.AdminPages
import java.io.ByteArrayOutputStream
import java.net.ServerSocket
import java.security.KeyPair
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Gegen einen echten SSH-Server in diesem Prozess. */
class SshClientTest {
    @get:Rule val folder = TemporaryFolder()
    private lateinit var ssh: FakeSsh

    @Before fun start() {
        ssh = FakeSsh(folder.root)
    }

    @After fun stop() = ssh.close()

    private fun client(known: String? = null, port: Int = ssh.port) = SshClient(listOf("127.0.0.1"), port, known)

    private fun hostKey(): String = failure<SshFailure.HostKeyUnknown> { client().connect(SshLogin.Password("rootpass")) }.hostKey

    private inline fun <reified T : SshFailure> failure(crossinline block: suspend () -> Any?): T {
        val error = runCatching { runBlocking { withTimeout(20_000) { block() } } }.exceptionOrNull()
        assertTrue("expected ${T::class.simpleName}, got $error", error is T)
        return error as T
    }

    @Test fun showsTheHostKeyBeforeSendingAPassword() {
        val unknown = failure<SshFailure.HostKeyUnknown> { client().connect(SshLogin.Password("rootpass")) }
        assertEquals(ssh.fingerprint, unknown.fingerprint)
        assertTrue(ssh.passwordsSeen.isEmpty())
    }

    @Test fun refusesAnotherHostKeyBeforeSendingAPassword() {
        val known = hostKey()
        ssh.hostKeys = FakeSsh.ecKeys()
        failure<SshFailure.HostKeyChanged> { client(known).connect(SshLogin.Password("rootpass")) }
        assertTrue(ssh.passwordsSeen.isEmpty())
    }

    @Test fun runsCommandsAndReportsTheirResult() = runBlocking {
        val connection = client(hostKey()).connect(SshLogin.Password("rootpass"))
        assertEquals(0 to "eins\nzwei\n", connection.execute("echo eins; sleep 0.2; echo zwei >&2"))
        assertEquals(3, connection.execute("exit 3").first)
        connection.close()
    }

    @Test fun triesAWrongPasswordOnlyOnce() {
        val known = hostKey()
        failure<SshFailure.Rejected> { client(known).connect(SshLogin.Password("falsch")) }
        assertEquals(listOf("falsch"), ssh.passwordsSeen.distinct())
        assertTrue("zu viele Versuche: $ssh.passwordsSeen", ssh.passwordsSeen.size <= 2)
    }

    @Test fun replacesThePasswordWithAKeyAndRevokesItAgain() = runBlocking {
        val known = hostKey()
        val keys = FakeSsh.ecKeys()
        failure<SshFailure.Rejected> { client(known).connect(SshLogin.Key(keys)) }
        ssh.authorizedKeys.parentFile!!.mkdirs()
        ssh.authorizedKeys.writeText("# ohne Zeilenende")
        val connection = client(known).connect(SshLogin.Password("rootpass"))
        assertTrue(connection.authorize(keys))
        assertTrue(connection.authorize(keys))
        assertEquals("# ohne Zeilenende", ssh.authorizedKeys.readLines().first())
        assertEquals(2, ssh.authorizedKeys.readLines().size)
        connection.close()

        // Mehrere Unterschriften, weil r und s je nach Zufall verschieden lang sind.
        repeat(12) {
            val withKey = client(known).connect(SshLogin.Key(keys))
            assertEquals(0, withKey.execute("true").first)
            withKey.close()
        }
        val last = client(known).connect(SshLogin.Key(keys))
        assertTrue(last.revoke(keys))
        last.close()
        assertEquals(listOf("# ohne Zeilenende"), ssh.authorizedKeys.readLines())
        failure<SshFailure.Rejected> { client(known).connect(SshLogin.Key(keys)) }
        Unit
    }

    @Test fun terminalSendsInputAndEnds() = runBlocking {
        val connection = client(hostKey()).connect(SshLogin.Password("rootpass"))
        val terminal = connection.openTerminal(command = null, columns = 80, rows = 24)
        val seen = ByteArrayOutputStream()
        terminal.resize(100, 30)
        terminal.write("echo a\$((40+2))b; exit\n".toByteArray())
        withTimeout(20_000) { terminal.read { bytes, count -> seen.write(bytes, 0, count) } }
        assertTrue(seen.toString(), "a42b" in seen.toString())
        connection.close()
    }

    @Test fun savesTheWholeLogNextToTheOpenTerminal() = runBlocking {
        val connection = client(hostKey()).connect(SshLogin.Password("rootpass"))
        val terminal = connection.openTerminal("echo a; exit 127", 80, 24, exportCommand = "seq 1 20000; echo Ende >&2")
        withTimeout(20_000) { terminal.read { _, _ -> } }
        assertEquals(127, terminal.exitStatus())
        val file = ByteArrayOutputStream()
        assertTrue(withTimeout(20_000) { terminal.export(file) })
        assertEquals(20_000, file.toString().trim().lines().count { it != "Ende" })
        connection.close()
        val broken = client(hostKey()).connect(SshLogin.Password("rootpass"))
        assertFalse("ein Fehler auf dem Server zählt nicht als vollständig", broken.openTerminal("true", 80, 24, "echo a; exit 1").export(ByteArrayOutputStream()))
        broken.close()
    }

    @Test fun tellsClosedPortsApart() {
        val free = ServerSocket(0).use { it.localPort }
        failure<SshFailure.Refused> { client(port = free).connect(SshLogin.Password("x")) }
    }

    private class MemorySettings(var value: SshSettings) : SshSettingsStore {
        override suspend fun read() = value
        override suspend fun write(settings: SshSettings) { value = settings }
    }

    private class MemoryKeys : SshKeys {
        val keys = mutableMapOf<String, KeyPair>()
        override fun getOrCreate(serverId: String) = keys.getOrPut(serverId) { FakeSsh.ecKeys() }
        override fun delete(serverId: String) { keys.remove(serverId) }
    }

    private val settings by lazy { MemorySettings(SshSettings(ssh.port)) }
    private val keys = MemoryKeys()
    private var viewOnly = false
    private val access by lazy { SshAccess(Server("s", "Tower", ServerAddress("https://127.0.0.1:444"), apiKey = "k"), settings, keys) { viewOnly } }
    private val target = TerminalTarget(TerminalTarget.Kind.SERVER)

    @Test fun setsUpAKeyOnceAndForgetsItOnBothSides() = runBlocking {
        settings.value = settings.value.copy(hostKey = hostKey())
        access.open(TerminalLogin.Password("rootpass", installKey = true), target, 80, 24).close()
        assertTrue(settings.value.keyInstalled)
        access.open(TerminalLogin.Key, target, 80, 24).close()
        assertEquals(1, ssh.passwordsSeen.size)
        assertTrue(access.forgetKey())
        assertTrue(keys.keys.isEmpty())
        assertFalse(settings.value.keyInstalled)
        assertEquals("", ssh.authorizedKeys.readText().trim())
    }

    @Test fun asksForThePasswordAgainWhenTheServerDroppedTheKey() {
        settings.value = settings.value.copy(hostKey = hostKey(), keyInstalled = true)
        failure<SshFailure.Rejected> { access.open(TerminalLogin.Key, target, 80, 24) }
        assertFalse(settings.value.keyInstalled)
    }

    @Test fun viewOnlyConnectsToNothing() {
        viewOnly = true
        failure<SshFailure.ViewOnly> { access.open(TerminalLogin.Password("rootpass", true), target, 80, 24) }
        assertTrue(ssh.passwordsSeen.isEmpty())
    }

    @Test fun containerNamesCannotCarryCommands() {
        listOf("a;reboot", "\$(reboot)", "a b", "-it", "", "a'b", "a\nb").forEach {
            assertTrue(it, runCatching { TerminalTarget(TerminalTarget.Kind.CONTAINER_LOG, it) }.isFailure)
            assertTrue(it, runCatching { AdminPages.containerPath(it) }.isFailure)
        }
        assertEquals("docker logs --timestamps --tail 5000 --follow ad-guard_1.x", TerminalTarget(TerminalTarget.Kind.CONTAINER_LOG, "ad-guard_1.x").command)
    }
}
