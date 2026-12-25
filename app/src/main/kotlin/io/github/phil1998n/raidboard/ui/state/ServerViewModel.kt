// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.state

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.data.ActionResult
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.api.withRates
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.follow
import io.github.phil1998n.raidboard.data.isOld
import io.github.phil1998n.raidboard.data.poll
import io.github.phil1998n.raidboard.data.store.AppData
import io.github.phil1998n.raidboard.data.store.NavigationArea
import io.github.phil1998n.raidboard.data.store.OverviewArea
import io.github.phil1998n.raidboard.data.store.Part
import io.github.phil1998n.raidboard.domain.*
import java.time.Instant
import kotlin.time.Duration
import kotlin.time.Duration.Companion.hours
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch

/** Stand des Plugins, wenn es läuft und die App ihn versteht. */
val Section<PluginInfo>.readyStatus: PluginStatus? get() = (data as? PluginInfo.Ready)?.status

/** Zustand des gewählten Servers. Abgefragt wird nur, was gerade sichtbar ist. */
@OptIn(ExperimentalCoroutinesApi::class)
class ServerViewModel(private val container: AppContainer, private val now: () -> Instant = Instant::now) : ViewModel() {
    private val refresh = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    private val pending = MutableStateFlow<Confirmation?>(null)
    private var pendingConnection: ServerConnection? = null

    val app: StateFlow<AppData?> = container.store.data
    val confirmation: StateFlow<Confirmation?> = pending.asStateFlow()
    /** `false`, solange nach der Rückkehr in die App noch alte Werte hinter der offenen Rückfrage stehen. */
    val canConfirm: Flow<Boolean> = pending.flatMapLatest { question ->
        if (question == null) flowOf(true) else sectionOf(question.action.area).map { !it.outdated }
    }
    val results: Flow<ActionResult> = container.connection.flatMapLatest { it?.results ?: emptyFlow() }

    private val permissions = section(60.seconds, Part.PERMISSIONS) { connection ->
        connection.refreshPermissions()
        connection.permissions.value ?: Permissions.NONE
    }
    private val system = section(5.seconds, Part.SYSTEM) { it.api.system() }
    private val temperatures = section(15.seconds, Part.TEMPERATURES) { it.api.temperatures() }
    private val storage = section(10.seconds, Part.STORAGE) { it.api.storage() }
    private val shares = section(60.seconds, Part.SHARES) { it.api.shares() }
    private val containers = section(10.seconds, Part.CONTAINERS) { it.api.containers() }
    private val containerStats: StateFlow<Section<ContainerStatsMap>> = container.connection.flatMapLatest { connection ->
        if (connection == null) flowOf(Section())
        // Nach einer Anmeldung als root sofort neu versuchen, dann gibt es den Ersatzweg.
        else connection.web.signedIn.flatMapLatest { follow(ContainerStatsMap(), stream = connection::containerStats, add = ContainerStatsMap::plus) }
    }.state(Section())
    private val parityHistory = section(5.minutes) { it.api.parityHistory() }
    private var lastTraffic: Pair<ServerConnection, List<NetworkInterface>>? = null
    val network = section(10.seconds, Part.NETWORK) { connection ->
        connection.api.network().withRates(lastTraffic?.takeIf { it.first === connection }?.second).also { networks ->
            lastTraffic = connection to networks
            attempt { container.store.learnWake(connection.server.id, wakeAddresses(networks)) }
        }
    }
    private val ups = section(30.seconds, Part.UPS) { it.ups() }
    /** Das Plugin misst nur alle fünf Minuten. Öfter nachzusehen zeigt nur schneller, was sich auf dem Server geändert hat. */
    val plugin: StateFlow<Section<PluginInfo>> = section(60.seconds) { connection ->
        connection.plugin().also { if (it is PluginInfo.Ready) finishPush(connection) }
    }
    private val freshPlugin = plugin.map { section -> section.readyStatus?.takeUnless { section.isStale || it.isStale(now()) } }.distinctUntilChanged()

    /** Aus dem Verlauf des Plugins. Ohne ihn gibt es keine Prognose. */
    private val forecasts: StateFlow<List<Forecast>> = combine(container.connection, freshPlugin.map { it?.isOk(PluginFeature.HISTORY) == true }.distinctUntilChanged()) { connection, measured ->
        connection?.takeIf { measured }
    }.distinctUntilChanged().flatMapLatest { connection ->
        if (connection == null) flowOf(emptyList())
        else poll(6.hours) { connection.history(HistorySpan.WEEKS) }.map { section -> section.data?.let { forecasts(it, now()) }.orEmpty() }
    }.state(emptyList())

    private var pushFinished: ServerConnection? = null

    /** Einmal je Verbindung genügt. Ohne gemerktes Passwort bleibt es bei einem Hinweis auf der Seite des Plugins. */
    private fun finishPush(connection: ServerConnection) {
        if (pushFinished === connection) return
        pushFinished = connection
        container.push?.launch { finish(connection) }
    }

    private val vms = section(10.seconds, Part.VMS) { it.api.virtualMachines() }
    private val unreadList = section(30.seconds) { it.api.notifications(archived = false) }
    private val archiveList = section(60.seconds) { it.api.notifications(archived = true) }

    val unreadCounts: StateFlow<Section<NotificationCounts>> = section(30.seconds) { it.api.unreadCounts() }

    val access: StateFlow<Access> = combine(
        permissions,
        app.map { it?.viewOnly ?: true },
        container.connection.flatMapLatest { it?.running ?: flowOf(emptySet()) },
        ::Access,
    ).state(currentAccess())

    /** Neustart, Herunterfahren, Mover und Plattenschlaf brauchen die Anmeldung als root, jetzt offen oder mit gemerktem Passwort. */
    private val powerSupported = container.connection.flatMapLatest { connection ->
        connection?.web?.signedIn?.combine(app) { signedIn, data ->
            signedIn || data?.rememberedPasswords?.contains(connection.server.id) == true
        } ?: flowOf(false)
    }.distinctUntilChanged()

    /** Ohne Verwaltungszugang fragt niemand danach, sonst käme bei jedem Öffnen eine abgelehnte Anmeldung heraus. */
    private val moverRunning: StateFlow<Section<Boolean?>> = combine(container.connection, powerSupported, app) { connection, supported, data ->
        connection?.takeIf { supported && data?.viewOnly == false }
    }.distinctUntilChanged().flatMapLatest { connection ->
        if (connection == null) flowOf(Section()) else poll(30.seconds, refresh, now = now) { connection.web.moverRunning() }
    }.state(Section())

    private val waking = MutableStateFlow<Pair<String, WakeState>?>(null)
    private var wakeJob: Job? = null
    private val wakeState = combine(system, app, waking) { system, data, waking ->
        val id = data?.activeServer?.id
        when {
            data == null || data.viewOnly || !system.failure.mayBeOff || data.wake[id]?.addresses.isNullOrEmpty() -> WakeState.UNAVAILABLE
            waking?.first == id -> waking?.second ?: WakeState.READY
            else -> WakeState.READY
        }
    }

    val overview = combine(system, temperatures, storage, containers, vms) { system, temperatures, storage, containers, vms ->
        OverviewUiState(system, temperatures, storage, containers, vms)
    }.combine(access) { state, access -> state.copy(access = access.on(state.storage)) }
        .combine(powerSupported) { state, supported -> state.copy(powerSupported = supported) }
        .combine(network) { state, network -> state.copy(network = network) }
        .combine(ups) { state, ups -> state.copy(ups = ups) }
        .combine(wakeState) { state, wake -> state.copy(wake = wake) }
        .combine(freshPlugin) { state, plugin -> state.copy(plugin = plugin) }
        .combine(forecasts) { state, forecasts -> state.copy(forecasts = forecasts) }
        .state(OverviewUiState(system.value, temperatures.value, storage.value, containers.value, vms.value, currentAccess().on(storage.value), false, network.value, ups.value))
    val storageScreen = combine(storage, shares, access, powerSupported, moverRunning) { storage, shares, access, rootReady, mover ->
        StorageUiState(storage, shares, access.on(storage), rootReady, mover)
    }.combine(freshPlugin) { state, plugin -> state.copy(plugin = plugin) }
        .combine(forecasts) { state, forecasts -> state.copy(forecasts = forecasts) }
        .state(StorageUiState(storage.value, shares.value, currentAccess().on(storage.value)))
    val parityScreen = combine(parityHistory, storage) { history, storage -> ParityUiState(history, storage.data?.parity) }.state(ParityUiState())
    private val updatesCheckedAt = app.map { data -> data?.activeServer?.let { data.updatesCheckedAt[it.id] } }
    private val pinned = app.map { data -> data?.activeServer?.let { data.pinned[it.id] }.orEmpty() }.distinctUntilChanged()
    val docker = combine(containers, containerStats, access, updatesCheckedAt, pinned) { all, stats, access, checked, pinned ->
        DockerUiState(all, stats, access.on(all), checked, pinned)
    }.state(DockerUiState(containers.value, access = currentAccess().on(containers.value)))
    val vmScreen = combine(vms, access) { vms, access -> VmsUiState(vms, access.on(vms)) }.state(VmsUiState(vms.value, currentAccess().on(vms.value)))
    val notifications = combine(unreadList, archiveList, access) { unread, archive, access -> NotificationsUiState(unread, archive, access.on(unread)) }
        .state(NotificationsUiState())

    /**
     * Alle eingerichteten Server in fester Reihenfolge, dazu der Demo-Server, solange er aktiv ist.
     * Nicht aktive Server werden nur gelesen und seltener abgefragt.
     */
    val servers: StateFlow<List<ServerSummary>> = app.filterNotNull()
        .map { data -> data.servers + listOfNotNull(data.activeServer?.takeIf { it.isDemo }) to data.activeServer?.id }
        .distinctUntilChanged()
        .flatMapLatest { (all, activeId) ->
            if (all.isEmpty()) flowOf(emptyList())
            else combine(all.map { summary(it, it.id == activeId) }) { it.toList() }
        }
        .state(emptyList())

    init {
        viewModelScope.launch {
            container.connection.collect { if (it !== pendingConnection) dismissConfirmation() }
        }
        viewModelScope.launch {
            results.collect {
                refresh.tryEmit(Unit)
                // Der Server meldet den neuen Zustand oft erst kurz nach der Aktion.
                delay(2.seconds)
                refresh.tryEmit(Unit)
            }
        }
    }

    /** Worauf sich Aktionen in [area] stützen. */
    private fun sectionOf(area: Area): StateFlow<Section<*>> = when (area) {
        Area.ARRAY, Area.POWER, Area.DRIVES -> storage
        Area.DOCKER -> containers
        Area.VMS -> vms
        Area.NOTIFICATIONS -> unreadList
    }

    private fun currentAccess() = Access(permissions.value, app.value?.viewOnly ?: true)

    fun containerDetail(id: String): Flow<ContainerUiState> {
        val logs = container.connection.filterNotNull().flatMapLatest { connection ->
            poll(5.seconds, refresh) { connection.api.containerLogs(id, LOG_LINES) }
        }
        return combine(containers, logs, containerStats, access, pinned) { all, log, stats, access, pinned ->
            ContainerUiState(all.data?.firstOrNull { it.id == id }, all, log, stats, access.on(all), pinned)
        }
    }

    fun setPinned(container: String, pinned: Boolean) = edit { app.value?.activeServer?.let { this.container.store.setPinned(it.id, container, pinned) } }

    /** Zählt den Platzbedarf einmal je Aufruf. Beim nächsten Mal zählt der Server neu. */
    suspend fun containerSize(id: String): Result<ContainerSize> =
        container.connection.value?.let { connection -> attempt { connection.api.containerSizes()[id] ?: ContainerSize.NONE } } ?: Result.failure(ApiFailure.Unreachable())

    /** Verlauf vom Plugin. Neue Werte kommen dort höchstens alle fünf Minuten dazu. */
    fun history(span: HistorySpan): Flow<Section<History?>> = container.connection.filterNotNull().flatMapLatest { connection ->
        poll(5.minutes, refresh) { connection.history(span) }
    }

    fun refresh() {
        refresh.tryEmit(Unit)
    }

    /** Führt eine Aktion aus oder stellt zuerst die Rückfrage. */
    fun request(action: ServerAction) {
        val connection = container.connection.value ?: return
        if (!access.value.on(sectionOf(action.area).value).run { canControl(action.area) && isReady }) return
        if (!action.needsConfirmation) return connection.run(action)
        // Neustart und Herunterfahren beenden dasselbe wie der Array-Stopp.
        val stopsArray = action == ServerAction.StopArray || action is ServerAction.PowerAction
        val startsArray = action is ServerAction.StartArray
        val question = Confirmation(action, connection.server.id, connection.server.name, checking = stopsArray || startsArray)
        pendingConnection = connection
        pending.value = question
        if (startsArray) viewModelScope.launch {
            val generation = container.networkGeneration()
            val encrypted = attempt { connection.api.storage() }.getOrNull()?.allDisks?.any { it.isEncrypted } == true
            val address = (connection.api as? GraphQlUnraidApi)?.answeredBy
            pending.update { current ->
                if (current !== question) current
                else question.copy(
                    checking = false, encryptedDisks = encrypted,
                    unencrypted = address?.takeIf { !it.isEncrypted }?.let { UnencryptedConsent(it, generation) },
                )
            }
        }
        if (stopsArray) viewModelScope.launch {
            val containers = attempt { connection.api.containers() }.getOrNull()
            val vms = attempt { connection.api.virtualMachines() }.getOrNull()
            val parity = attempt { connection.api.storage() }.getOrNull()?.parity
            pending.update { current ->
                if (current !== question) current
                else question.copy(
                    checking = false,
                    runningContainers = containers?.count { it.state != ContainerState.STOPPED },
                    runningVms = vms?.count { it.state == VmState.RUNNING || it.state == VmState.PAUSED },
                    parityActive = parity?.isActive,
                )
            }
        }
    }

    /** [arrayPassword] geht nur an den Start des Arrays und wird nirgends aufgehoben. */
    fun confirm(arrayPassword: String? = null) {
        val question = pending.value ?: return
        val connection = pendingConnection
        dismissConfirmation()
        if (question.checking || sectionOf(question.action.area).value.outdated || connection == null || connection !== container.connection.value) return
        val action = question.action
        connection.run(
            if (action is ServerAction.StartArray && !arrayPassword.isNullOrEmpty()) ServerAction.StartArray(arrayPassword, question.unencrypted)
            else action,
        )
    }

    fun dismissConfirmation() {
        pending.value = null
        pendingConnection = null
    }

    /** Weckt den gewählten Server und fragt danach öfter nach, bis er antwortet. */
    fun wake() {
        val data = app.value?.takeUnless { it.viewOnly } ?: return
        val id = data.activeServer?.id ?: return
        val addresses = data.wake[id]?.addresses?.takeIf { it.isNotEmpty() } ?: return
        wakeJob?.cancel()
        waking.value = id to WakeState.SENDING
        wakeJob = viewModelScope.launch {
            val sent = attempt { container.waker.wake(addresses) }.getOrDefault(false)
            waking.value = id to if (sent) WakeState.WAITING else WakeState.NO_HOME_NETWORK
            if (!sent) return@launch
            repeat(WAKE_CHECKS) {
                delay(WAKE_PAUSE)
                if (app.value?.activeServer?.id != id || system.value.run { data != null && isConfirmed }) {
                    waking.value = null
                    return@launch
                }
                refresh.tryEmit(Unit)
            }
            waking.value = id to WakeState.NO_ANSWER
        }
    }

    /** Eine leere Liste schaltet das Wecken für diesen Server ab. */
    fun setWake(serverId: String, addresses: List<MacAddress>) = edit { container.store.setWake(serverId, WakeSettings(addresses, manual = true)) }

    fun activate(serverId: String?) = edit { container.store.activate(serverId) }
    fun remove(serverId: String) = edit { container.removeServer(serverId) }
    fun setLockEnabled(enabled: Boolean) = edit { container.store.setLockEnabled(enabled) }
    fun setViewOnly(enabled: Boolean) = edit { container.store.setViewOnly(enabled) }
    fun setAreaVisible(area: NavigationArea, visible: Boolean) = edit { container.store.setAreaVisible(area, visible) }

    fun setOverviewOrder(order: List<OverviewArea>) = edit { container.store.setOverviewOrder(order) }

    fun setOverviewVisible(area: OverviewArea, visible: Boolean) = edit { container.store.setOverviewVisible(area, visible) }

    fun resetOverview() = edit { container.store.resetOverview() }

    fun removeRemoteAddress(server: Server) = edit { container.store.saveServer(server.copy(remote = null)) }

    /** Vertraut nach ausdrücklicher Bestätigung einem neuen Zertifikat für eine Adresse des aktiven Servers. */
    fun trustCertificate(address: String, certificate: CertificateInfo) = edit {
        val server = app.value?.activeServer?.takeUnless { it.isDemo } ?: return@edit
        fun ServerAddress.repinned() = if (url == address) copy(pinnedCertificate = certificate.sha256) else this
        container.store.saveServer(server.copy(local = server.local.repinned(), remote = server.remote?.repinned()))
    }

    private fun summary(server: Server, active: Boolean): Flow<ServerSummary> {
        val empty = ServerSummary(server.id, server.name, active)
        if (active) return combine(system, storage) { a, b -> empty.copy(system = a, storage = b) }
        return flow {
            val api = GraphQlUnraidApi(server, container.networkGeneration)
            try {
                emitAll(
                    combine(kept(server, Part.SYSTEM) { api.system() }, kept(server, Part.STORAGE) { api.storage() }) { a, b ->
                        empty.copy(system = a, storage = b)
                    },
                )
            } finally {
                api.close()
            }
        }
    }

    private fun <T> kept(server: Server, part: Part<T>, load: suspend () -> T): Flow<Section<T>> =
        poll(30.seconds, refresh, container.lastSeen.section(server.id, part).run { copy(outdated = updatedAt?.isOld(now()) == true) }, now, load)
            .onEach { container.lastSeen.keep(server.id, part, it) }

    private fun edit(block: suspend () -> Unit) {
        // Schlägt das Speichern fehl, zeigt die Oberfläche weiter den gespeicherten Stand.
        viewModelScope.launch { attempt(block) }
    }

    private fun <T> Flow<T>.state(initial: T) =
        stateIn(viewModelScope, SharingStarted.WhileSubscribed(STOP_AFTER_MILLIS), initial)

    /** Mit [part] bleiben die Werte auch nach einem Neustart der App und beim Serverwechsel erhalten. */
    private fun <T> section(interval: Duration, part: Part<T>? = null, load: suspend (ServerConnection) -> T): StateFlow<Section<T>> {
        var last: Last<T>? = null
        fun kept(server: Server) = part?.let { container.lastSeen.section(server.id, it) } ?: Section()
        return container.connection.flatMapLatest { connection ->
            // Beim Start der App dauert es einen Moment, bis die Verbindung angelegt ist. Bis dahin bleibt das Letzte stehen.
            if (connection == null) return@flatMapLatest if (app.value?.activeServer == null) flowOf(Section()) else emptyFlow()
            flow {
                container.lastSeen.load()
                val initial = last?.takeIf { it.connection === connection }?.resumed(now()) ?: kept(connection.server)
                emitAll(
                    poll(interval, refresh, initial, now) { load(connection) }.onEach { section ->
                        last = Last(connection, section, now())
                        if (part != null) container.lastSeen.keep(connection.server.id, part, section)
                    },
                )
            }
        }.state(app.value?.activeServer?.let(::kept) ?: Section())
    }

    /** [at]: wann zuletzt jemand zusah, auch wenn der Server da nicht geantwortet hat. */
    private class Last<T>(val connection: ServerConnection, val section: Section<T>, val at: Instant) {
        fun resumed(now: Instant): Section<T> {
            val outdated = section.outdated || section.updatedAt?.isOld(now) == true
            // Ein alter Fehler sagt nichts mehr darüber, ob der Server jetzt erreichbar ist.
            return section.copy(refreshing = false, failure = section.failure.takeUnless { at.isOld(now) }, outdated = outdated)
        }
    }

    /** Ein ausgeschalteter Server antwortet gar nicht. Bei jedem anderen Fehler läuft er. */
    private val ApiFailure?.mayBeOff get() = this is ApiFailure.Unreachable || this is ApiFailure.Timeout

    private companion object {
        const val STOP_AFTER_MILLIS = 5_000L
        const val LOG_LINES = 300
        /** Fünf Minuten. Server mit vielen Platten brauchen so lange zum Starten. */
        const val WAKE_CHECKS = 60
        val WAKE_PAUSE = 5.seconds
    }
}
