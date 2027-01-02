// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.state

import android.os.SystemClock
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.ssh.LogBuffer
import io.github.phil1998n.raidboard.data.ssh.LogEntry
import io.github.phil1998n.raidboard.domain.*
import java.io.OutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.connectbot.terminal.TerminalEmulator
import org.connectbot.terminal.TerminalEmulatorFactory

sealed interface TerminalState {
    data object Connecting : TerminalState
    /** Der Server ist neu oder zeigt einen anderen Schlüssel als beim letzten Mal. */
    data class ConfirmHost(val hostKey: String, val fingerprint: String, val changed: Boolean) : TerminalState
    data class Login(val rejected: Boolean) : TerminalState
    data class Open(val emulator: TerminalEmulator, val keyNotInstalled: Boolean) : TerminalState
    /** [entries] sind die neuesten Zeilen, die letzte zuletzt. [ended] heißt, dass nichts mehr nachkommt. */
    data class Log(val entries: List<LogEntry>, val ended: Boolean = false, val keyNotInstalled: Boolean = false, val saving: Boolean = false) : TerminalState
    /** [noShell]: Im Container gibt es kein Programm für eine Konsole. */
    /** Der Dateimanager ist verbunden, siehe [FilesViewModel]. */
    data object Files : TerminalState
    data class Ended(val noShell: Boolean = false) : TerminalState
    data class Failed(val failure: SshFailure, val port: Int) : TerminalState
}

/** Ruft [onExpired] auf, wenn jemand länger als [limitMillis] weg ist, spätestens bei der Rückkehr. */
class AwayLimit(
    private val scope: CoroutineScope,
    private val limitMillis: Long = 10 * 60_000L,
    // Zählt anders als delay() auch weiter, während das Handy schläft.
    private val now: () -> Long = SystemClock::elapsedRealtime,
    private val onExpired: () -> Unit,
) {
    private var leftAt: Long? = null
    private var timer: Job? = null

    fun left() {
        leftAt = now()
        timer?.cancel()
        timer = scope.launch {
            delay(limitMillis)
            expire()
        }
    }

    fun returned() {
        timer?.cancel()
        if (leftAt?.let { now() - it >= limitMillis } == true) expire()
        leftAt = null
    }

    private fun expire() {
        leftAt = null
        onExpired()
    }
}

/** Der gemeinsame Weg zu einer root-Verbindung: Hostschlüssel bestätigen, anmelden, Fehler zeigen. */
abstract class SshViewModel(protected val access: TerminalAccess) : ViewModel() {
    protected val stateFlow = MutableStateFlow<TerminalState>(TerminalState.Connecting)
    val state: StateFlow<TerminalState> = stateFlow.asStateFlow()
    protected var job: Job? = null

    fun connect() = run {
        val settings = access.settings()
        // Ohne bestätigten Hostschlüssel bricht die Verbindung vor jeder Anmeldung ab. Das leere Passwort geht nie raus.
        if (settings.keyInstalled || settings.hostKey == null) open(if (settings.keyInstalled) TerminalLogin.Key else TerminalLogin.Password("", false))
        else stateFlow.value = TerminalState.Login(rejected = false)
    }

    fun signIn(password: String, installKey: Boolean) = run { open(TerminalLogin.Password(password, installKey)) }

    fun trustHost(hostKey: String) = run {
        access.confirmHostKey(hostKey)
        connect()
    }

    fun setPort(port: Int) = run {
        access.setPort(port)
        connect()
    }

    private fun run(block: suspend () -> Unit) {
        val previous = job
        job = viewModelScope.launch {
            previous?.cancelAndJoin()
            stateFlow.value = TerminalState.Connecting
            try {
                block()
            } catch (e: SshFailure) {
                stateFlow.value = when (e) {
                    is SshFailure.HostKeyUnknown -> TerminalState.ConfirmHost(e.hostKey, e.fingerprint, changed = false)
                    is SshFailure.HostKeyChanged -> TerminalState.ConfirmHost(e.hostKey, e.fingerprint, changed = true)
                    is SshFailure.Rejected -> TerminalState.Login(rejected = true)
                    else -> TerminalState.Failed(e, access.settings().port)
                }
            }
        }
    }

    /** Bleibt so lange, wie die Verbindung gebraucht wird. */
    protected abstract suspend fun open(login: TerminalLogin)

    protected suspend fun keyNotInstalled(login: TerminalLogin) = login is TerminalLogin.Password && login.installKey && !access.settings().keyInstalled
}

/** Ein Terminal zum Server, der beim Öffnen gewählt war. Es endet, sobald der Bildschirm verlassen wird. */
class TerminalViewModel(
    connection: ServerConnection,
    private val target: TerminalTarget,
    private val cleanup: CoroutineScope,
    private val createEmulator: (onInput: (ByteArray) -> Unit, onResize: (Int, Int) -> Unit) -> TerminalEmulator = ::terminalEmulator,
) : SshViewModel(connection.terminal) {
    val serverName = connection.server.name
    private val away = AwayLimit(viewModelScope) { if (stateFlow.value is TerminalState.Open || stateFlow.value is TerminalState.Log) job?.cancel() }

    fun left() = away.left()
    fun returned() = away.returned()

    init {
        connect()
    }

    override suspend fun open(login: TerminalLogin) {
        val session = access.open(login, target, COLUMNS, ROWS)
        val keyNotInstalled = keyNotInstalled(login)
        if (target.kind == TerminalTarget.Kind.CONTAINER_LOG) return showLog(session, keyNotInstalled)
        var typed = false
        val input = Channel<suspend () -> Unit>(Channel.UNLIMITED)
        var emulator: TerminalEmulator? = null
        var noShell = false
        val writer = viewModelScope.launch {
            // Eine Reihe für Eingaben und Größe, damit nichts überholt.
            for (send in input) try {
                send()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                break // Die Verbindung ist weg. Das Lesen endet dann ebenfalls.
            }
        }
        try {
            emulator = createEmulator({ typed = true; input.trySend { session.write(it) } }, { columns, rows -> input.trySend { session.resize(columns, rows) } })
            stateFlow.value = TerminalState.Open(emulator, keyNotInstalled)
            session.read { bytes, count -> emulator.writeInput(bytes, 0, count) }
            // Nach einer Eingabe kann der Rückgabewert auch vom letzten Befehl stammen.
            noShell = target.kind == TerminalTarget.Kind.CONTAINER_SHELL && !typed && session.exitStatus() in NOT_EXECUTABLE
        } catch (_: java.io.IOException) {
            // Abgerissene Verbindung, die Oberfläche bietet neu verbinden an.
        } finally {
            writer.cancel()
            stateFlow.value = TerminalState.Ended(noShell)
            cleanup.launch {
                session.close()
                launch(Dispatchers.Main) { emulator?.close() }
            }
        }
    }

    private suspend fun showLog(session: TerminalSession, keyNotInstalled: Boolean) {
        val buffer = LogBuffer()
        val changed = Channel<Unit>(Channel.CONFLATED)
        logSession = session
        stateFlow.value = TerminalState.Log(emptyList(), keyNotInstalled = keyNotInstalled)
        val show = viewModelScope.launch(Dispatchers.Default) {
            for (change in changed) {
                val entries = buffer.snapshot()
                stateFlow.update { if (it is TerminalState.Log) it.copy(entries = entries) else it }
                delay(LOG_PAUSE_MILLIS)
            }
        }
        try {
            session.read { bytes, count ->
                buffer.add(bytes, count)
                changed.trySend(Unit)
            }
            // Bei einem gestoppten Container ist das Log einfach zu Ende. Die Verbindung bleibt dann für das Speichern offen.
            if (session.exitStatus() != null) {
                buffer.finish()
                show.cancelAndJoin()
                stateFlow.update { if (it is TerminalState.Log) it.copy(entries = buffer.snapshot(), ended = true) else it }
                awaitCancellation()
            }
        } catch (_: java.io.IOException) {
            // Was schon da ist, bleibt lesbar.
        } finally {
            withContext(NonCancellable) { show.cancelAndJoin() }
            // Vor dem Schließen gemerkt, denn das Speichern läuft noch über dieselbe Verbindung.
            val closing = export
            logSession = null
            buffer.finish()
            stateFlow.value = TerminalState.Log(buffer.snapshot(), ended = true, keyNotInstalled = keyNotInstalled, saving = closing?.isActive == true)
            cleanup.launch {
                closing?.join()
                session.close()
            }
        }
    }

    private var logSession: TerminalSession? = null
    private var export: Job? = null

    /** Schreibt das vollständige Log vom Server. Geht das nicht, stehen in der Datei die angezeigten Zeilen und [onDone] meldet `false`. */
    fun saveLog(open: () -> OutputStream?, onDone: (complete: Boolean?) -> Unit) {
        val shown = stateFlow.value as? TerminalState.Log ?: return
        if (shown.saving) return
        val session = logSession
        stateFlow.value = shown.copy(saving = true)
        export = viewModelScope.launch {
            val complete = try {
                withContext(Dispatchers.IO) {
                    (open() ?: throw java.io.IOException()).use { target ->
                        if (session != null) return@use session.export(target)
                        target.write(shown.entries.joinToString("") { "${it.at?.let { at -> "$at " }.orEmpty()}${it.text}\n" }.toByteArray())
                        false
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            } finally {
                stateFlow.update { if (it is TerminalState.Log) it.copy(saving = false) else it }
            }
            onDone(complete)
        }
    }

    private companion object {
        /** So meldet Docker, dass das Programm im Container fehlt oder sich nicht starten lässt. */
        val NOT_EXECUTABLE = 126..127
        const val LOG_PAUSE_MILLIS = 250L
        const val COLUMNS = 80
        const val ROWS = 24
    }
}

private fun terminalEmulator(onInput: (ByteArray) -> Unit, onResize: (Int, Int) -> Unit): TerminalEmulator =
    TerminalEmulatorFactory.create(onKeyboardInput = onInput, onResize = { onResize(it.columns, it.rows) })
