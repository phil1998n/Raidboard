// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.ssh

import com.jcraft.jsch.Channel
import com.jcraft.jsch.ChannelExec
import com.jcraft.jsch.ChannelShell
import com.jcraft.jsch.HostKey
import com.jcraft.jsch.HostKeyRepository
import com.jcraft.jsch.JSch
import com.jcraft.jsch.JSchAlgoNegoFailException
import com.jcraft.jsch.JSchException
import com.jcraft.jsch.JSchHostKeyException
import com.jcraft.jsch.Session
import com.jcraft.jsch.SocketFactory
import com.jcraft.jsch.UserInfo
import io.github.phil1998n.raidboard.domain.SshFailure
import io.github.phil1998n.raidboard.domain.TerminalSession
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.ConnectException
import java.net.InetSocketAddress
import java.net.Socket
import java.security.KeyPair
import java.security.MessageDigest
import java.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext

sealed interface SshLogin {
    class Password(val password: String) : SshLogin
    class Key(val keys: KeyPair) : SshLogin
}

/**
 * Verbindung als root. [hosts] sind die Adressen des Servers in der Reihenfolge, in der sie versucht werden.
 * [knownHostKey] ist der bestätigte Hostschlüssel. Fehlt er oder weicht er ab, bricht die Verbindung ab, bevor
 * Passwort oder Unterschrift gesendet werden.
 */
class SshClient(private val hosts: List<String>, private val port: Int, private val knownHostKey: String?) {
    suspend fun connect(login: SshLogin): SshConnection {
        val host = reachableHost()
        val keys = PinnedHostKey(knownHostKey)
        val jsch = JSch().apply {
            hostKeyRepository = keys
            if (login is SshLogin.Key) addIdentity(KeyIdentity(login.keys), null)
        }
        val line = Line()
        val session = jsch.getSession("root", host, port).apply {
            setSocketFactory(line)
            ALGORITHMS.forEach(::setConfig)
            setConfig("server_host_key", keys.algorithms)
            setConfig("PreferredAuthentications", if (login is SshLogin.Key) "publickey" else "password,keyboard-interactive")
            // Nach fünf falschen Versuchen trennt sshd ohnehin. Raidboard fragt lieber nach jedem neu.
            setConfig("MaxAuthTries", "1")
            if (login is SshLogin.Password) {
                setPassword(login.password)
                userInfo = PasswordAnswers(login.password)
            }
            serverAliveInterval = 20_000
            serverAliveCountMax = 3
        }
        try {
            runInterruptible(Dispatchers.IO) { session.connect(CONNECT_TIMEOUT) }
        } catch (e: Exception) {
            line.orCut { session.disconnect() }
            throw if (e is JSchException) e.translate(keys) else e
        }
        return SshConnection(session, line)
    }

    private suspend fun reachableHost(): String {
        var refused = false
        for (host in hosts) {
            try {
                runInterruptible(Dispatchers.IO) { Socket().use { it.connect(InetSocketAddress(host, port), CONNECT_TIMEOUT) } }
                return host
            } catch (e: IOException) {
                refused = refused || e is ConnectException
            }
        }
        throw if (refused) SshFailure.Refused() else SshFailure.Unreachable()
    }

    private fun JSchException.translate(keys: PinnedHostKey): SshFailure = when {
        this is JSchHostKeyException -> keys.seen.let {
            when {
                it == null -> SshFailure.Other(message.orEmpty())
                keys.known == null -> SshFailure.HostKeyUnknown(it, fingerprint(it))
                else -> SshFailure.HostKeyChanged(it, fingerprint(it))
            }
        }
        this is JSchAlgoNegoFailException -> SshFailure.Incompatible()
        message.orEmpty().startsWith("Auth fail") || message.orEmpty().startsWith("Auth cancel") || message.orEmpty().contains("Too many authentication") -> SshFailure.Rejected()
        else -> SshFailure.Other(message.orEmpty())
    }

    companion object {
        internal const val CONNECT_TIMEOUT = 10_000

        /**
         * Nur Verfahren, die Android ohne Zusatzbibliothek kann und die heute als sicher gelten. OpenSSH auf Unraid
         * bietet sie von sich aus an. SHA-1, CBC und kurze Gruppen fehlen mit Absicht.
         */
        private val ALGORITHMS = mapOf(
            "kex" to "ecdh-sha2-nistp256,ecdh-sha2-nistp384,ecdh-sha2-nistp521,diffie-hellman-group16-sha512,diffie-hellman-group14-sha256",
            "cipher.c2s" to "aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes128-ctr",
            "cipher.s2c" to "aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes128-ctr",
            "mac.c2s" to "hmac-sha2-256-etm@openssh.com,hmac-sha2-512-etm@openssh.com,hmac-sha2-256",
            "mac.s2c" to "hmac-sha2-256-etm@openssh.com,hmac-sha2-512-etm@openssh.com,hmac-sha2-256",
            "StrictHostKeyChecking" to "yes",
        )

        /** Wie `ssh-keygen -lf` ihn anzeigt. */
        fun fingerprint(hostKey: String): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(Base64.getDecoder().decode(hostKey.substringAfter(' ')))
            return "SHA256:" + Base64.getEncoder().withoutPadding().encodeToString(digest)
        }
    }
}

/** Kennt höchstens einen Schlüssel, gespeichert als "Art Base64". */
private class PinnedHostKey(val known: String?) : HostKeyRepository {
    @Volatile var seen: String? = null

    /** Derselbe Server hat mehrere Schlüssel. Verlangt wird die Art, die bestätigt wurde, sonst sähe das nach einem Wechsel aus. */
    val algorithms: String = when (known?.substringBefore(' ')) {
        null -> "ecdsa-sha2-nistp256,ecdsa-sha2-nistp384,ecdsa-sha2-nistp521,rsa-sha2-512,rsa-sha2-256"
        "ssh-rsa" -> "rsa-sha2-512,rsa-sha2-256"
        else -> known.substringBefore(' ')
    }

    override fun check(host: String, key: ByteArray): Int {
        val offered = "${typeOf(key)} ${Base64.getEncoder().encodeToString(key)}"
        seen = offered
        return when (known) {
            null -> HostKeyRepository.NOT_INCLUDED
            offered -> HostKeyRepository.OK
            else -> HostKeyRepository.CHANGED
        }
    }

    private fun typeOf(key: ByteArray): String {
        val length = key.take(4).fold(0) { sum, byte -> (sum shl 8) or (byte.toInt() and 0xFF) }
        return String(key, 4, length.coerceIn(0, key.size - 4), Charsets.US_ASCII)
    }

    override fun add(hostkey: HostKey?, ui: UserInfo?) = Unit
    override fun remove(host: String?, type: String?) = Unit
    override fun remove(host: String?, type: String?, key: ByteArray?) = Unit
    override fun getKnownHostsRepositoryID() = "raidboard"
    override fun getHostKey(): Array<HostKey> = emptyArray()
    override fun getHostKey(host: String?, type: String?): Array<HostKey> = emptyArray()
}

/** Manche Server fragen das Passwort interaktiv ab. Beantwortet wird nur eine einzelne, verdeckte Frage. */
private class PasswordAnswers(private val password: String) : UserInfo, com.jcraft.jsch.UIKeyboardInteractive {
    override fun getPassphrase(): String? = null
    override fun getPassword() = password
    override fun promptPassword(message: String?) = true
    override fun promptPassphrase(message: String?) = false
    override fun promptYesNo(message: String?) = false
    override fun showMessage(message: String?) = Unit
    override fun promptKeyboardInteractive(
        destination: String?, name: String?, instruction: String?, prompt: Array<out String>, echo: BooleanArray,
    ): Array<String>? = if (prompt.isEmpty()) emptyArray() else if (prompt.size == 1 && !echo[0]) arrayOf(password) else null
}

/**
 * Die Leitung selbst. Stockt das Netz, blockiert das Schreiben und hält dabei die Sperren, die JSch auch zum Trennen
 * braucht. Dann hilft nur, sie zu kappen.
 */
internal class Line : SocketFactory {
    @Volatile private var socket: Socket? = null

    override fun createSocket(host: String, port: Int) = Socket().also {
        socket = it
        it.connect(InetSocketAddress(host, port), SshClient.CONNECT_TIMEOUT)
    }
    override fun getInputStream(socket: Socket): InputStream = socket.getInputStream()
    override fun getOutputStream(socket: Socket): OutputStream = socket.getOutputStream()

    suspend fun orCut(end: () -> Unit) = withContext(NonCancellable + Dispatchers.IO) {
        val cut = launch {
            delay(PATIENCE_MILLIS)
            runCatching { socket?.close() }
        }
        try {
            end()
        } finally {
            cut.cancel()
        }
    }

    private companion object {
        const val PATIENCE_MILLIS = 3_000L
    }
}

class SshConnection internal constructor(private val session: Session, private val line: Line) {
    /** Öffnet eine Shell. Mit ihr endet auch die Verbindung. [command] läuft darin statt der normalen Anmeldung. */
    suspend fun openTerminal(command: String?, columns: Int, rows: Int, exportCommand: String? = null): TerminalSession = runInterruptible(Dispatchers.IO) {
        val channel: Channel = if (command == null) {
            (session.openChannel("shell") as ChannelShell).apply { setPtyType("xterm-256color", columns, rows, 0, 0) }
        } else {
            (session.openChannel("exec") as ChannelExec).apply {
                setPty(true)
                setPtyType("xterm-256color", columns, rows, 0, 0)
                setCommand(command)
            }
        }
        val input = channel.inputStream
        val output = channel.outputStream
        channel.connect(10_000)
        SshTerminal(channel, input, output, ::close) { target -> exportCommand != null && copy(exportCommand, target) }
    }

    /** Führt einen Befehl aus und liefert seinen Rückgabewert mit beiden Ausgaben. */
    suspend fun execute(command: String, input: String = ""): Pair<Int, String> = runInterruptible(Dispatchers.IO) {
        val channel = session.openChannel("exec") as ChannelExec
        try {
            val output = ByteArrayOutputStream()
            channel.setCommand(command)
            channel.setInputStream(input.byteInputStream())
            channel.setErrStream(output)
            val stream = channel.inputStream
            channel.connect(10_000)
            stream.copyTo(output)
            while (!channel.isClosed) Thread.sleep(20)
            channel.exitStatus to output.toString("UTF-8")
        } finally {
            channel.disconnect()
        }
    }

    /** Schreibt die Ausgabe eines Befehls fortlaufend weg, ohne sie im Speicher zu sammeln. */
    private suspend fun copy(command: String, target: OutputStream): Boolean {
        val channel = session.openChannel("exec") as ChannelExec
        return try {
            runInterruptible(Dispatchers.IO) {
                channel.setCommand(command)
                val stream = channel.inputStream
                channel.connect(10_000)
                stream.copyTo(target)
                target.flush()
                channel.awaitExit() == 0
            }
        } finally {
            line.orCut { channel.disconnect() }
        }
    }

    /**
     * Führt [command] aus, schreibt fortlaufend nach [output] und füttert ihn über [input]. Liefert den Rückgabewert oder
     * `null` bei abgerissener Verbindung. Ein Abbruch schließt den Kanal, denn das Schreiben lässt sich sonst nicht unterbrechen.
     */
    suspend fun run(command: String, output: OutputStream, errors: OutputStream, input: ((OutputStream) -> Unit)? = null): Int? = coroutineScope {
        val channel = withContext(Dispatchers.IO) { session.openChannel("exec") as ChannelExec }
        val guard = launch {
            try {
                awaitCancellation()
            } finally {
                line.orCut { channel.disconnect() }
            }
        }
        try {
            runInterruptible(Dispatchers.IO) {
                channel.setCommand(command)
                channel.setErrStream(errors)
                val stream = channel.inputStream
                val sink = if (input == null) null else OpenOnly(channel, channel.outputStream)
                channel.connect(10_000)
                if (sink != null && input != null) try {
                    sink.use(input)
                } catch (e: SourceFailure) {
                    throw e
                } catch (_: IOException) {
                    // Der Befehl hat vorher aufgegeben, etwa bei vollem Laufwerk. Der Rückgabewert sagt, warum.
                }
                stream.copyTo(output, 32 * 1024)
                channel.awaitExit()
            }
        } finally {
            guard.cancel()
        }
    }

    /**
     * Trägt den öffentlichen Schlüssel ein, höchstens einmal. Unraid sichert /root/.ssh auf dem Boot-Laufwerk, er
     * übersteht also einen Neustart. Der Schlüssel kommt über die Standardeingabe, nicht als Teil des Befehls.
     */
    suspend fun authorize(keys: KeyPair): Boolean = execute(AUTHORIZE, keys.authorizedKey() + "\n").first == 0

    /** Nimmt den Schlüssel wieder heraus. */
    suspend fun revoke(keys: KeyPair): Boolean = execute(REVOKE, keys.authorizedKey() + "\n").first == 0

    suspend fun close() = line.orCut { session.disconnect() }

    private companion object {
        const val AUTHORIZE = "umask 077; read -r key && f=\$HOME/.ssh/authorized_keys && mkdir -p \$HOME/.ssh && touch \"\$f\" && " +
            "{ grep -qxF -- \"\$key\" \"\$f\" || { [ -z \"\$(tail -c1 \"\$f\")\" ] || echo >> \"\$f\"; printf '%s\\n' \"\$key\" >> \"\$f\"; }; }"
        const val REVOKE = "umask 077; read -r key && f=\$HOME/.ssh/authorized_keys && { [ ! -f \"\$f\" ] || " +
            "{ grep -vxF -- \"\$key\" \"\$f\" > \"\$f.raidboard\"; [ \$? -le 1 ] && cat \"\$f.raidboard\" > \"\$f\"; r=\$?; rm -f \"\$f.raidboard\"; [ \$r -eq 0 ]; }; }"
    }
}

/** JSch verwirft nach dem Schließen still, was noch kommt. Ein Abbruch läse die Datei sonst trotzdem bis zum Ende. */
private class OpenOnly(private val channel: ChannelExec, private val target: OutputStream) : OutputStream() {
    override fun write(byte: Int) = write(byteArrayOf(byte.toByte()), 0, 1)
    override fun write(bytes: ByteArray, offset: Int, length: Int) {
        if (channel.isClosed || !channel.isConnected) throw IOException("channel closed")
        target.write(bytes, offset, length)
    }
    override fun flush() = target.flush()
    override fun close() = target.close()
}

/** Der Rückgabewert kommt erst kurz nach dem Ende der Ausgabe. */
private fun Channel.awaitExit(): Int? {
    repeat(50) {
        if (isClosed) return exitStatus.takeIf { it >= 0 }
        Thread.sleep(20)
    }
    return null
}

private class SshTerminal(
    private val channel: Channel,
    private val input: InputStream,
    private val output: OutputStream,
    private val end: suspend () -> Unit,
    private val copyLog: suspend (OutputStream) -> Boolean,
) : TerminalSession {
    override suspend fun read(onData: (ByteArray, Int) -> Unit) = runInterruptible(Dispatchers.IO) {
        val buffer = ByteArray(16 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            onData(buffer, count)
        }
    }

    override suspend fun write(bytes: ByteArray) = runInterruptible(Dispatchers.IO) {
        output.write(bytes)
        output.flush()
    }

    override suspend fun resize(columns: Int, rows: Int) = runInterruptible(Dispatchers.IO) {
        when (channel) {
            is ChannelShell -> channel.setPtySize(columns, rows, 0, 0)
            is ChannelExec -> channel.setPtySize(columns, rows, 0, 0)
        }
    }

    override suspend fun exitStatus() = runInterruptible(Dispatchers.IO) { channel.awaitExit() }
    override suspend fun export(target: OutputStream) = copyLog(target)
    override suspend fun close() = end()
}
