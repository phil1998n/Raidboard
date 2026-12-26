// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import java.io.File
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.spec.ECGenParameterSpec
import java.util.concurrent.CopyOnWriteArrayList
import org.apache.sshd.common.config.keys.AuthorizedKeyEntry
import org.apache.sshd.common.config.keys.KeyUtils
import org.apache.sshd.common.keyprovider.KeyPairProvider
import org.apache.sshd.common.util.io.PathUtils
import org.apache.sshd.core.CoreModuleProperties
import org.apache.sshd.server.SshServer
import org.apache.sshd.server.channel.ChannelSession
import org.apache.sshd.server.shell.ProcessShellFactory

/** Echter SSH-Server im Testprozess. Er führt Befehle mit [home] als Heimatverzeichnis aus. */
class FakeSsh(private val home: File) : AutoCloseable {
    val password = "rootpass"
    val passwordsSeen = CopyOnWriteArrayList<String>()
    val commandsSeen = CopyOnWriteArrayList<String>()
    /** Was das Profil des Servers vor jedem Befehl ausgibt. */
    @Volatile var greeting = ""
    /** Shell-Zeilen vor jedem Befehl, etwa um einen anderen Befehl zu ersetzen. */
    @Volatile var prelude = ""
    val authorizedKeys = File(home, ".ssh/authorized_keys")
    private val shell = listOf("/bin/sh", "/system/bin/sh").first { File(it).exists() }
    var hostKeys = ecKeys()
        set(value) {
            field = value
            server.keyPairProvider = KeyPairProvider.wrap(value)
        }

    // Android kennt kein Heimatverzeichnis, die Bibliothek verlangt aber eins, bevor sie startet.
    init {
        PathUtils.setUserHomeFolderResolver { home.toPath() }
    }

    private val server: SshServer = SshServer.setUpDefaultServer().apply {
        host = "127.0.0.1"
        keyPairProvider = KeyPairProvider.wrap(hostKeys)
        setPasswordAuthenticator { user, given, _ -> passwordsSeen += given; user == "root" && given == password }
        setPublickeyAuthenticator { user, key, _ ->
            user == "root" && authorizedKeys.exists() && AuthorizedKeyEntry.readAuthorizedKeys(authorizedKeys.toPath())
                .any { KeyUtils.compareKeys(it.resolvePublicKey(null, null), key) }
        }
        setCommandFactory { channel, command ->
            commandsSeen += command
            val script = File.createTempFile("command", ".sh", home).apply { writeText("export HOME=${home.path}\n$prelude\n${greeting()}$command") }
            Shell(shell, script.path).createShell(channel)
        }
        shellFactory = Shell(shell, "-i")
        start()
    }

    private fun greeting() = if (greeting.isEmpty()) "" else "printf '" + greeting.replace("\u0000", "\\000") + "'\n"

    /** So viel darf ein Kanal schicken, ohne dass der Server es bestätigt. */
    fun setWindow(bytes: Long) = CoreModuleProperties.WINDOW_SIZE.set(server, bytes)

    val port get() = server.port
    val fingerprint: String get() = KeyUtils.getFingerPrint(hostKeys.public)
    override fun close() = server.stop(true)

    /** Startet genau diesen Befehl. Die Bibliothek ruft sonst alles über /bin/sh auf, und das fehlt unter Android 8. */
    private class Shell(vararg command: String) : ProcessShellFactory("sh", *command) {
        override fun resolveEffectiveCommand(channel: ChannelSession, rawCommand: String, parsedElements: List<String>) = parsedElements
    }

    companion object {
        fun ecKeys(): KeyPair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
    }
}
