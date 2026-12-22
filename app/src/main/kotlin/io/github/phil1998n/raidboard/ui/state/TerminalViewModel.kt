// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.state

import android.os.SystemClock
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.domain.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.connectbot.terminal.TerminalEmulator
import org.connectbot.terminal.TerminalEmulatorFactory

sealed interface TerminalState {
    data object Connecting : TerminalState
    /** Der Server ist neu oder zeigt einen anderen Schlüssel als beim letzten Mal. */
    data class ConfirmHost(val hostKey: String, val fingerprint: String, val changed: Boolean) : TerminalState
    data class Login(val rejected: Boolean) : TerminalState
    data class Open(val emulator: TerminalEmulator, val keyNotInstalled: Boolean) : TerminalState
    data object Ended : TerminalState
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

/** Ein Terminal zum Server, der beim Öffnen gewählt war. Es endet, sobald der Bildschirm verlassen wird. */
class TerminalViewModel(
    connection: ServerConnection,
    private val target: TerminalTarget,
    private val cleanup: CoroutineScope,
    private val createEmulator: (onInput: (ByteArray) -> Unit, onResize: (Int, Int) -> Unit) -> TerminalEmulator = ::terminalEmulator,
) : ViewModel() {
    val serverName = connection.server.name
    private val access = connection.terminal
    private val stateFlow = MutableStateFlow<TerminalState>(TerminalState.Connecting)
    val state: StateFlow<TerminalState> = stateFlow.asStateFlow()
    private var job: Job? = null
    private val away = AwayLimit(viewModelScope) { if (stateFlow.value is TerminalState.Open) job?.cancel() }

    fun left() = away.left()
    fun returned() = away.returned()

    init {
        connect()
    }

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

    private suspend fun open(login: TerminalLogin) {
        val session = access.open(login, target, COLUMNS, ROWS)
        val input = Channel<suspend () -> Unit>(Channel.UNLIMITED)
        var emulator: TerminalEmulator? = null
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
            emulator = createEmulator({ input.trySend { session.write(it) } }, { columns, rows -> input.trySend { session.resize(columns, rows) } })
            stateFlow.value = TerminalState.Open(emulator, login is TerminalLogin.Password && login.installKey && !access.settings().keyInstalled)
            session.read { bytes, count -> emulator.writeInput(bytes, 0, count) }
        } catch (_: java.io.IOException) {
            // Abgerissene Verbindung, die Oberfläche bietet neu verbinden an.
        } finally {
            writer.cancel()
            stateFlow.value = TerminalState.Ended
            cleanup.launch {
                session.close()
                launch(Dispatchers.Main) { emulator?.close() }
            }
        }
    }

    private companion object {
        const val COLUMNS = 80
        const val ROWS = 24
    }
}

private fun terminalEmulator(onInput: (ByteArray) -> Unit, onResize: (Int, Int) -> Unit): TerminalEmulator =
    TerminalEmulatorFactory.create(onKeyboardInput = onInput, onResize = { onResize(it.columns, it.rows) })
