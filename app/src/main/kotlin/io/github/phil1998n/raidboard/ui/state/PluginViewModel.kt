// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.state

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.failureOrNull
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Plan
import io.github.phil1998n.raidboard.domain.PluginAnswer
import io.github.phil1998n.raidboard.domain.PluginCommand
import io.github.phil1998n.raidboard.domain.PushLevel
import io.github.phil1998n.raidboard.push.Push
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch

/** Worauf sich eine Änderung am Plugin bezieht, damit nur dort etwas dreht. */
data class PluginWork(val what: String) {
    companion object {
        val PUSH = PluginWork("push")
        val TEST = PluginWork("test")
        val NEW_PLAN = PluginWork("plan")
    }
}

/** Änderungen am Plugin des Servers, der beim Öffnen gewählt war, immer eine nach der anderen. */
class PluginViewModel(private val connection: ServerConnection, private val push: Push?, private val onChanged: () -> Unit) : ViewModel() {
    class Result(val work: PluginWork, val failure: ApiFailure?, val answer: PluginAnswer?)

    private val busyState = MutableStateFlow<PluginWork?>(null)
    val busy: StateFlow<PluginWork?> = busyState.asStateFlow()

    /** Wartet auf die Anmeldung als root. Danach geht es mit [retry] weiter. */
    private val signInState = MutableStateFlow(false)
    val signIn: StateFlow<Boolean> = signInState.asStateFlow()
    private val resultChannel = Channel<Result>(Channel.BUFFERED)
    val results: Flow<Result> = resultChannel.receiveAsFlow()
    private var waiting: (() -> Unit)? = null

    fun run(command: PluginCommand, work: PluginWork) = start(work) { connection.web.plugin(command) }

    fun save(plan: Plan) = start(PluginWork.NEW_PLAN) {
        val answer = connection.web.plugin(PluginCommand.SavePlan(plan))
        // Ältere Fassungen des Plugins schalten beim Speichern immer ein. Bei neueren ändert das nichts mehr.
        if (!plan.enabled) connection.web.plugin(PluginCommand.EnablePlan(plan.id, false))
        answer
    }

    fun connectPush(level: PushLevel) = start(PluginWork.PUSH) { push?.connect(connection, level); null }

    fun disconnectPush() = start(PluginWork.PUSH) { push?.disconnect(connection); null }

    fun testPush() = start(PluginWork.TEST) { push?.test(connection) }

    private fun start(work: PluginWork, task: suspend () -> PluginAnswer?) {
        if (busyState.value != null) return
        busyState.value = work
        viewModelScope.launch {
            val result = attempt(task)
            val failure = result.failureOrNull()
            busyState.value = null
            if (failure is ApiFailure.SignInRequired || failure is ApiFailure.PasswordRejected) {
                waiting = { start(work, task) }
                signInState.value = true
                return@launch
            }
            resultChannel.send(Result(work, failure, result.getOrNull()))
            onChanged()
        }
    }

    fun retry() {
        signInState.value = false
        waiting?.invoke()
        waiting = null
    }

    fun cancelSignIn() {
        signInState.value = false
        waiting = null
    }
}
