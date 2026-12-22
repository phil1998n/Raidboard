package io.github.phil1998n.raidboard

import io.github.phil1998n.raidboard.data.ssh.SshClient
import io.github.phil1998n.raidboard.data.ssh.SshLogin
import io.github.phil1998n.raidboard.domain.SshFailure
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.ServerSocket
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.spec.ECGenParameterSpec
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.apache.sshd.common.config.keys.AuthorizedKeyEntry
import org.apache.sshd.common.config.keys.KeyUtils
import org.apache.sshd.common.keyprovider.KeyPairProvider
import org.apache.sshd.server.SshServer
import org.apache.sshd.server.shell.ProcessShellCommandFactory
import org.apache.sshd.server.shell.ProcessShellFactory
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Gegen einen echten SSH-Server in diesem Prozess. Er führt Befehle in einem leeren Heimatverzeichnis aus. */
class SshClientTest {
    @get:Rule val folder = TemporaryFolder()
    private val hostKeys = ecKeys()
    private val passwords = CopyOnWriteArrayList<String>()
    private lateinit var server: SshServer
    private val authorized get() = File(folder.root, ".ssh/authorized_keys")

    private fun ecKeys(): KeyPair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()

    @Before fun start() {
        server = SshServer.setUpDefaultServer().apply {
            host = "127.0.0.1"
            keyPairProvider = KeyPairProvider.wrap(hostKeys)
            setPasswordAuthenticator { user, password, _ -> passwords += password; user == "root" && password == "rootpass" }
            setPublickeyAuthenticator { user, key, _ ->
                user == "root" && authorized.exists() && AuthorizedKeyEntry.readAuthorizedKeys(authorized.toPath())
                    .any { KeyUtils.compareKeys(it.resolvePublicKey(null, null), key) }
            }
            setCommandFactory { channel, command ->
                ProcessShellCommandFactory.INSTANCE.createCommand(channel, "/bin/sh -c 'export HOME=${folder.root}; . ${script(command)}'")
            }
            shellFactory = ProcessShellFactory("sh", "/bin/sh", "-i")
            start()
        }
    }

    private fun script(command: String) = folder.newFile().apply { writeText(command) }.path

    @After fun stop() = server.stop(true)

    private fun client(known: String? = null, port: Int = server.port) = SshClient(listOf("127.0.0.1"), port, known)

    private fun hostKey(): String = failure<SshFailure.HostKeyUnknown> { client().connect(SshLogin.Password("rootpass")) }.hostKey

    private inline fun <reified T : SshFailure> failure(crossinline block: suspend () -> Any?): T {
        val error = runCatching { runBlocking { withTimeout(20_000) { block() } } }.exceptionOrNull()
        assertTrue("expected ${T::class.simpleName}, got $error", error is T)
        return error as T
    }

    @Test fun showsTheHostKeyBeforeSendingAPassword() {
        val unknown = failure<SshFailure.HostKeyUnknown> { client().connect(SshLogin.Password("rootpass")) }
        assertEquals(KeyUtils.getFingerPrint(hostKeys.public), unknown.fingerprint)
        assertTrue(passwords.isEmpty())
    }

    @Test fun refusesAnotherHostKeyBeforeSendingAPassword() {
        val known = hostKey()
        server.keyPairProvider = KeyPairProvider.wrap(ecKeys())
        failure<SshFailure.HostKeyChanged> { client(known).connect(SshLogin.Password("rootpass")) }
        assertTrue(passwords.isEmpty())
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
        assertEquals(listOf("falsch"), passwords.distinct())
        assertTrue("zu viele Versuche: $passwords", passwords.size <= 2)
    }

    @Test fun replacesThePasswordWithAKeyAndRevokesItAgain() = runBlocking {
        val known = hostKey()
        val keys = ecKeys()
        failure<SshFailure.Rejected> { client(known).connect(SshLogin.Key(keys)) }
        authorized.parentFile!!.mkdirs()
        authorized.writeText("# ohne Zeilenende")
        val connection = client(known).connect(SshLogin.Password("rootpass"))
        assertTrue(connection.authorize(keys))
        assertTrue(connection.authorize(keys))
        assertEquals("# ohne Zeilenende", authorized.readLines().first())
        assertEquals(2, authorized.readLines().size)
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
        assertEquals(listOf("# ohne Zeilenende"), authorized.readLines())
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

    @Test fun tellsClosedPortsApart() {
        val free = ServerSocket(0).use { it.localPort }
        failure<SshFailure.Refused> { client(port = free).connect(SshLogin.Password("x")) }
    }
}
