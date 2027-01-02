// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.ssh

import io.github.phil1998n.raidboard.domain.FileSession
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.SshFailure
import io.github.phil1998n.raidboard.domain.SshSettings
import io.github.phil1998n.raidboard.domain.TerminalAccess
import io.github.phil1998n.raidboard.domain.TerminalLogin
import io.github.phil1998n.raidboard.domain.TerminalSession
import io.github.phil1998n.raidboard.domain.TerminalTarget
import java.security.GeneralSecurityException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl

/** Wo die SSH-Einstellungen eines Servers liegen. */
interface SshSettingsStore {
    suspend fun read(): SshSettings
    suspend fun write(settings: SshSettings)
}

/** SSH geht direkt zum Server und damit auch dann, wenn API und Weboberfläche nicht antworten. */
class SshAccess(
    private val server: Server,
    private val store: SshSettingsStore,
    private val keys: SshKeys,
    private val userShares: String = "/mnt/user",
    private val isViewOnly: () -> Boolean,
) : TerminalAccess {
    private val hosts = server.addresses.map { it.url.toHttpUrl().host }.distinct()

    override suspend fun settings() = store.read()
    override suspend fun setPort(port: Int) = store.write(store.read().copy(port = port))
    override suspend fun confirmHostKey(hostKey: String) = store.write(store.read().copy(hostKey = hostKey))

    override suspend fun open(login: TerminalLogin, target: TerminalTarget, columns: Int, rows: Int): TerminalSession =
        signIn(login) { it.openTerminal(target.command, columns, rows, target.exportCommand) }

    override suspend fun openFiles(login: TerminalLogin): FileSession = signIn(login) { SshFiles(it, userShares) }

    private suspend fun <T> signIn(login: TerminalLogin, open: suspend (SshConnection) -> T): T {
        if (isViewOnly()) throw SshFailure.ViewOnly()
        val connection = connect(login)
        try {
            if (login is TerminalLogin.Password && login.installKey && connection.authorize(key())) {
                store.write(store.read().copy(keyInstalled = true))
            }
            return open(connection)
        } catch (e: Exception) {
            connection.close()
            throw e.asFailure()
        }
    }

    override suspend fun forgetKey(): Boolean {
        val removed = try {
            val connection = connect(TerminalLogin.Key)
            try {
                connection.revoke(key())
            } finally {
                connection.close()
            }
        } catch (_: SshFailure) {
            false
        }
        withContext(Dispatchers.IO) { keys.delete(server.id) }
        store.write(store.read().copy(keyInstalled = false))
        return removed
    }

    private suspend fun connect(login: TerminalLogin): SshConnection {
        val settings = store.read()
        val client = SshClient(hosts, settings.port, settings.hostKey)
        return try {
            client.connect(
                when (login) {
                    TerminalLogin.Key -> SshLogin.Key(key())
                    is TerminalLogin.Password -> SshLogin.Password(login.password)
                },
            )
        } catch (e: SshFailure.Rejected) {
            // Der Schlüssel wurde auf dem Server entfernt. Ab jetzt wieder nach dem Passwort fragen.
            if (login == TerminalLogin.Key) store.write(settings.copy(keyInstalled = false))
            throw e
        } catch (e: Exception) {
            throw e.asFailure()
        }
    }

    private suspend fun key() = try {
        withContext(Dispatchers.IO) { keys.getOrCreate(server.id) }
    } catch (e: GeneralSecurityException) {
        throw SshFailure.Other(e.message.orEmpty())
    }

    private fun Exception.asFailure() = when (this) {
        is SshFailure, is kotlinx.coroutines.CancellationException -> this
        else -> SshFailure.Other(message.orEmpty())
    }
}
