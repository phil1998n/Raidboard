// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data

import io.github.phil1998n.raidboard.data.api.DemoUnraidApi
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.ssh.DemoTerminalAccess
import io.github.phil1998n.raidboard.data.web.DemoWebAdmin
import io.github.phil1998n.raidboard.data.web.PasswordStore
import io.github.phil1998n.raidboard.data.web.WebSession
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.ContainerStats
import io.github.phil1998n.raidboard.domain.Permissions
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.TerminalAccess
import io.github.phil1998n.raidboard.domain.UnraidApi
import io.github.phil1998n.raidboard.domain.WebAdmin
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class ActionResult(val action: ServerAction, val failure: ApiFailure?)

/** Die Verbindung zum gerade gewählten Server samt Rechten und laufenden Aktionen. */
class ServerConnection(
    val server: Server,
    private val scope: CoroutineScope,
    private val isViewOnly: () -> Boolean = { false },
    networkGeneration: () -> Int = { 0 },
    val api: UnraidApi = if (server.isDemo) DemoUnraidApi() else GraphQlUnraidApi(server, networkGeneration),
    passwords: PasswordStore = PasswordStore.None,
    val terminal: TerminalAccess = DemoTerminalAccess(isViewOnly),
) {
    /** Verwaltung über die Weboberfläche, mit eigener Anmeldung als root. */
    val web: WebAdmin = if (api is GraphQlUnraidApi) WebSession(api::http, passwords, isViewOnly) else DemoWebAdmin(isViewOnly)

    private val permissionState = MutableStateFlow<Permissions?>(null)
    private val runningTargets = MutableStateFlow<Set<String>>(emptySet())
    private val resultFlow = MutableSharedFlow<ActionResult>(extraBufferCapacity = 8, onBufferOverflow = BufferOverflow.DROP_OLDEST)

    /** `null`, solange die Rechte nicht gelesen werden konnten. Dann ist nichts erlaubt. */
    val permissions: StateFlow<Permissions?> = permissionState.asStateFlow()
    val running: StateFlow<Set<String>> = runningTargets.asStateFlow()
    val results: SharedFlow<ActionResult> = resultFlow.asSharedFlow()

    suspend fun refreshPermissions() {
        permissionState.value = api.permissions()
    }

    /** Die API blieb zuletzt stumm. Dann nicht bei jedem Öffnen wieder erst auf sie warten. */
    @Volatile private var statsFromWeb = false

    /** Auslastung der Container von der API oder, wenn die nichts schickt, aus der Weboberfläche. */
    fun containerStats(): Flow<Pair<String, ContainerStats>> {
        if (server.isDemo) return api.containerStats()
        if (statsFromWeb) return webStats(ApiFailure.NoStats())
        return api.containerStats().catch { failure ->
            if (failure !is ApiFailure) throw failure
            statsFromWeb = failure is ApiFailure.NoStats
            emitAll(webStats(failure))
        }
    }

    private fun webStats(apiFailure: ApiFailure) = web.containerStats().catch { failure ->
        if (failure !is ApiFailure) throw failure
        statsFromWeb = false
        val signInHelps = failure is ApiFailure.SignInRequired || failure is ApiFailure.PasswordRejected
        throw if (apiFailure is ApiFailure.NoStats) ApiFailure.NoStats(signInHelps) else apiFailure
    }

    /** Startet eine Aktion unabhängig vom sichtbaren Bildschirm. Läuft das Ziel schon, passiert nichts. */
    fun run(action: ServerAction) {
        if (action.target in runningTargets.getAndUpdate { it + action.target }) return
        scope.launch {
            val failure = try {
                if (isViewOnly() || (action !is ServerAction.PowerAction && permissionState.value?.allows(action) != true)) throw ApiFailure.MissingPermission()
                when {
                    server.isDemo -> api.run(action)
                    action == ServerAction.RestartServer -> web.reboot()
                    action == ServerAction.ShutDownServer -> web.shutDown()
                    else -> api.run(action)
                }
                null
            } catch (e: ApiFailure) {
                e
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                ApiFailure.OutcomeUnknown(e)
            } finally {
                runningTargets.update { it - action.target }
            }
            resultFlow.emit(ActionResult(action, failure))
        }
    }

    /** Wartet laufende Aktionen ab, damit ein Serverwechsel sie nicht abbricht. */
    suspend fun closeWhenIdle() {
        running.first { it.isEmpty() }
        (web as? WebSession)?.close()
        (api as? GraphQlUnraidApi)?.close()
    }
}
