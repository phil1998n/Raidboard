// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data

import io.github.phil1998n.raidboard.data.api.DemoUnraidApi
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.plugin.DemoPlugin
import io.github.phil1998n.raidboard.data.plugin.PLUGIN_STATUS_FILE
import io.github.phil1998n.raidboard.data.plugin.RAIDBOARD_PLUGIN
import io.github.phil1998n.raidboard.data.plugin.parseHistory
import io.github.phil1998n.raidboard.data.plugin.parsePluginStatus
import io.github.phil1998n.raidboard.data.ssh.DemoTerminalAccess
import io.github.phil1998n.raidboard.data.web.DemoWebAdmin
import io.github.phil1998n.raidboard.data.web.PasswordStore
import io.github.phil1998n.raidboard.data.web.WebSession
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Area
import io.github.phil1998n.raidboard.domain.ArrayState
import io.github.phil1998n.raidboard.domain.ContainerStats
import io.github.phil1998n.raidboard.domain.History
import io.github.phil1998n.raidboard.domain.HistorySpan
import io.github.phil1998n.raidboard.domain.Permissions
import io.github.phil1998n.raidboard.domain.PluginFeature
import io.github.phil1998n.raidboard.domain.PluginInfo
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.SmartReport
import io.github.phil1998n.raidboard.domain.TerminalAccess
import io.github.phil1998n.raidboard.domain.UnraidApi
import io.github.phil1998n.raidboard.domain.UpsStatus
import io.github.phil1998n.raidboard.domain.WebAdmin
import java.time.Instant
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.delay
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

/** [updates]: gefundene Updates nach einer Suche, `null` ohne Suche oder wenn die Zahl nicht zu lesen war. */
data class ActionResult(val action: ServerAction, val failure: ApiFailure?, val updates: Int? = null, val batch: BatchOutcome? = null)

/** [failed] nennt auch, was nach einem Verbindungsabbruch gar nicht erst versucht wurde. */
data class BatchOutcome(val done: Int, val failed: List<String>, val failure: ApiFailure?)

/** Die Verbindung zum gerade gewählten Server samt Rechten und laufenden Aktionen. */
class ServerConnection(
    val server: Server,
    private val scope: CoroutineScope,
    private val isViewOnly: () -> Boolean = { false },
    networkGeneration: () -> Int = { 0 },
    val api: UnraidApi = if (server.isDemo) DemoUnraidApi() else GraphQlUnraidApi(server, networkGeneration),
    passwords: PasswordStore = PasswordStore.None,
    val terminal: TerminalAccess = DemoTerminalAccess(isViewOnly),
    /** Merkt sich über den Neustart der App hinaus, wann der Server zuletzt nach Updates gesucht hat. */
    private val onUpdatesChecked: suspend (Instant) -> Unit = {},
    /** Beginn und Ende jeder Aktion, das Ende mit Ergebnis. Auch für Aktionen, die einen Serverwechsel überdauern. */
    private val onAction: (ServerAction, ActionResult?) -> Unit = { _, _ -> },
    private val arrayCheckInterval: Duration = 3.seconds,
    private val spinCheckInterval: Duration = 2.seconds,
) {
    private val demoPlugin = DemoPlugin()

    /** Verwaltung über die Weboberfläche, mit eigener Anmeldung als root. */
    val web: WebAdmin = if (api is GraphQlUnraidApi) WebSession(api::http, passwords, isViewOnly, connectTo = api::httpAt) else DemoWebAdmin(demoPlugin, isViewOnly)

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

    /** Plugins ändern sich selten, einmal je Verbindung genügt. */
    @Volatile private var hasNut: Boolean? = null

    /**
     * Die API kennt nur den eingebauten Dienst apcupsd. Hängt die USV am NUT-Plugin, kommen die Werte aus der
     * Weboberfläche. Nur dann, denn dafür meldet sich die App als root an.
     */
    suspend fun ups(): UpsStatus? {
        api.ups()?.let { return it }
        if (server.isDemo) return null
        return try {
            val nut = hasNut ?: (NUT_PLUGIN in api.plugins()).also { hasNut = it }
            if (nut) web.nutUps() else null
        } catch (_: ApiFailure.ServerError) {
            null // Beim nächsten Abruf noch einmal, auch die Frage nach dem Plugin.
        } catch (_: ApiFailure.MissingPermission) {
            null // „Nur ansehen“ schließt die Anmeldung als root aus.
        } catch (_: ApiFailure.NotUnraid) {
            null // Eine Fassung des Plugins ohne diese Seite.
        }
    }

    @Volatile private var hasPlugin = false

    /** Stand des Raidboard-Plugins. Ohne Plugin kostet das nur die Frage nach den installierten. */
    suspend fun plugin(): PluginInfo {
        if (server.isDemo) return PluginInfo.Ready(demoPlugin.status())
        // Die Liste steht auf dem USB-Stick. Ist das Plugin einmal gefunden, genügt sein eigener Stand.
        if (!hasPlugin) hasPlugin = RAIDBOARD_PLUGIN in api.plugins()
        val info = if (hasPlugin) parsePluginStatus(api.lastLogLine(PLUGIN_STATUS_FILE)) else PluginInfo.Missing
        // Vielleicht wurde es gerade entfernt. Dann beim nächsten Mal wieder nachsehen.
        if (info == PluginInfo.Unreadable) hasPlugin = false
        return info
    }

    /** `null`, wenn es noch keinen gibt. */
    suspend fun history(span: HistorySpan): History? =
        if (server.isDemo) demoPlugin.history(span) else parseHistory(api.lastLogLine(span.file))

    /** Vom Plugin aufgehobene Werte sind auch bei schlafender Platte da und brauchen keine Anmeldung. */
    suspend fun smart(disk: String, device: String): SmartReport {
        if (!server.isDemo) {
            val status = (attempt { plugin() }.getOrNull() as? PluginInfo.Ready)?.status
            status?.takeUnless { it.isStale(Instant.now()) }?.smartOf(disk)?.let { return it.report }
        }
        return web.smart(disk, device)
    }

    private fun webStats(apiFailure: ApiFailure) = web.containerStats().catch { failure ->
        if (failure !is ApiFailure) throw failure
        statsFromWeb = false
        val signInHelps = failure is ApiFailure.SignInRequired || failure is ApiFailure.PasswordRejected
        throw if (apiFailure is ApiFailure.NoStats) ApiFailure.NoStats(signInHelps) else apiFailure
    }

    /** Startet mehrere Container-Aktionen nacheinander. Jeder Container gilt als beschäftigt, bis er dran war. */
    private suspend fun runBatch(batch: ServerAction.ContainerBatch): BatchOutcome {
        // Woran schon eine andere Aktion arbeitet, bleibt außen vor.
        val before = runningTargets.getAndUpdate { it + batch.containers.map(ServerAction::target) }
        val (busy, mine) = batch.containers.partition { it.target in before }
        val waiting = mine.toMutableList()
        val failed = busy.map { it.name }.toMutableList()
        var firstFailure: ApiFailure? = null
        try {
            while (waiting.isNotEmpty()) {
                // „Nur ansehen“ gilt sofort, nicht erst nach dem letzten Container.
                if (isViewOnly()) {
                    firstFailure = firstFailure ?: ApiFailure.MissingPermission()
                    break
                }
                val next = waiting.first()
                val failure = attempt { api.run(next) }.failureOrNull()
                waiting.removeAt(0)
                runningTargets.update { it - next.target }
                if (failure == null) continue
                failed += next.name
                if (firstFailure == null) firstFailure = failure
                // Ohne sichere Verbindung nicht weitermachen: Was ankam, wäre bei jedem weiteren unklar.
                if (failure !is ApiFailure.ServerError) break
            }
        } finally {
            runningTargets.update { it - waiting.map(ServerAction::target).toSet() }
        }
        failed += waiting.map { it.name }
        return BatchOutcome(batch.containers.size - failed.size, failed, firstFailure)
    }

    /** Ein falsches Passwort meldet Unraid nicht als Fehler, das Array bleibt nur stehen. */
    private suspend fun startEncryptedArray(action: ServerAction.StartArray) {
        api.run(action)
        repeat(ARRAY_CHECKS) {
            delay(arrayCheckInterval)
            // Fällt die Nachfrage aus, bleibt der angenommene Start stehen, und die Anzeige zeigt den echten Zustand.
            val state = attempt { api.storage() }.getOrNull()?.state ?: return
            if (state != ArrayState.STOPPED) return
        }
        throw ApiFailure.ArrayStillStopped()
    }

    /** Unraid bietet das alles nur bei laufendem Array an und nicht, solange die Parität arbeitet. */
    private suspend fun runOnDrives(action: ServerAction) {
        val storage = api.storage()
        if (storage.state != ArrayState.STARTED || storage.parity.isActive) {
            throw if (action == ServerAction.StartMover) ApiFailure.MoverUnavailable() else ApiFailure.NotApplied()
        }
        when (action) {
            ServerAction.StartMover -> web.startMover()
            is ServerAction.SpinAllDisks -> web.spin(null, action.up)
            is ServerAction.SpinDisk -> {
                web.spin(action.name, action.up)
                repeat(SPIN_CHECKS) {
                    delay(spinCheckInterval)
                    // Fällt die Nachfrage aus oder nennt der Server keinen Zustand, zeigt ihn die nächste Abfrage.
                    val spinning = attempt { api.storage() }.getOrNull()?.allDisks?.firstOrNull { it.name == action.name }?.spinning ?: return
                    if (spinning == action.up) return
                }
                throw if (action.up) ApiFailure.NotApplied() else ApiFailure.DiskStillAwake()
            }
            else -> throw ApiFailure.Unsupported()
        }
    }

    /** Startet eine Aktion unabhängig vom sichtbaren Bildschirm. Ist das Ziel schon beschäftigt, passiert nichts. */
    fun run(action: ServerAction) {
        val before = runningTargets.getAndUpdate { if (action.isBlockedBy(it)) it else it + action.target }
        if (action.isBlockedBy(before)) return
        onAction(action, null)
        scope.launch {
            var updates: Int? = null
            var batch: BatchOutcome? = null
            val failure = try {
                if (isViewOnly() || (!action.area.needsRoot && permissionState.value?.allows(action) != true)) throw ApiFailure.MissingPermission()
                when {
                    action == ServerAction.CheckForUpdates -> {
                        updates = checkForUpdates()
                        attempt { onUpdatesChecked(Instant.now()) }
                    }
                    action is ServerAction.ContainerBatch -> batch = runBatch(action)
                    action is ServerAction.StartArray && action.password != null -> startEncryptedArray(action)
                    server.isDemo -> {
                        api.run(action)
                        if (action == ServerAction.StartMover) web.startMover()
                    }
                    action.area == Area.DRIVES -> runOnDrives(action)
                    action == ServerAction.RestartServer -> web.reboot()
                    action == ServerAction.ShutDownServer -> web.shutDown()
                    else -> api.run(action)
                }
                batch?.failure
            } catch (e: ApiFailure) {
                e
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                ApiFailure.OutcomeUnknown(e)
            } finally {
                runningTargets.update { it - action.target }
            }
            val result = ActionResult(action, failure, updates, batch)
            onAction(action, result)
            resultFlow.emit(result)
        }
    }

    /** Lässt den Server suchen und zählt danach die Container mit Update. */
    private suspend fun checkForUpdates(): Int? {
        try {
            try {
                api.run(ServerAction.CheckForUpdates)
            } catch (e: ApiFailure) {
                // Ältere API ohne diese Suche, oder sie ist dort gescheitert. Die Weboberfläche kann es auch.
                if (e !is ApiFailure.Unsupported && (e !is ApiFailure.ServerError || e.isGatewayTimeout)) throw e
                try {
                    web.checkForUpdates()
                } catch (_: ApiFailure.SignInRequired) {
                    throw e
                }
            }
        } catch (e: ApiFailure) {
            // Viele Container brauchen länger, als Unraids Webserver auf eine Antwort wartet. Der Server sucht trotzdem weiter.
            throw if (e is ApiFailure.OutcomeUnknown || (e is ApiFailure.ServerError && e.isGatewayTimeout)) ApiFailure.StillSearching() else e
        }
        return try {
            api.containers().count { it.updateAvailable == true }
        } catch (_: ApiFailure) {
            null
        }
    }

    private val ApiFailure.ServerError.isGatewayTimeout get() = detail == "HTTP 504"

    /** Wartet laufende Aktionen ab, damit ein Serverwechsel sie nicht abbricht. */
    suspend fun closeWhenIdle() {
        running.first { it.isEmpty() }
        (web as? WebSession)?.close()
        (api as? GraphQlUnraidApi)?.close()
    }

    private companion object {
        const val ARRAY_CHECKS = 5
        /** Eine Festplatte braucht zum Anlaufen oft zehn Sekunden. */
        const val SPIN_CHECKS = 8
        const val NUT_PLUGIN = "nut-dw.plg"
    }
}
