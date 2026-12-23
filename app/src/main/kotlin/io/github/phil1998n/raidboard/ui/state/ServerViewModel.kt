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
import io.github.phil1998n.raidboard.data.poll
import io.github.phil1998n.raidboard.data.store.AppData
import io.github.phil1998n.raidboard.data.store.NavigationArea
import io.github.phil1998n.raidboard.data.store.OverviewArea
import io.github.phil1998n.raidboard.domain.*
import java.time.Duration.between
import java.time.Instant
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch

/** Zustand des gewählten Servers. Abgefragt wird nur, was gerade sichtbar ist. */
@OptIn(ExperimentalCoroutinesApi::class)
class ServerViewModel(private val container: AppContainer) : ViewModel() {
    private val refresh = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    private val pending = MutableStateFlow<Confirmation?>(null)
    private var pendingConnection: ServerConnection? = null

    val app: StateFlow<AppData?> = container.store.data
    val confirmation: StateFlow<Confirmation?> = pending.asStateFlow()
    val results: Flow<ActionResult> = container.connection.flatMapLatest { it?.results ?: emptyFlow() }

    private val permissions = section(60.seconds) { connection ->
        connection.refreshPermissions()
        connection.permissions.value ?: Permissions.NONE
    }
    private val system = section(5.seconds) { it.api.system() }
    private val temperatures = section(15.seconds) { it.api.temperatures() }
    private val storage = section(10.seconds) { it.api.storage() }
    private val shares = section(60.seconds) { it.api.shares() }
    private val containers = section(10.seconds) { it.api.containers() }
    private val containerStats: StateFlow<Section<ContainerStatsMap>> = container.connection.flatMapLatest { connection ->
        if (connection == null) flowOf(Section())
        // Nach einer Anmeldung als root sofort neu versuchen, dann gibt es den Ersatzweg.
        else connection.web.signedIn.flatMapLatest { follow(ContainerStatsMap(), stream = connection::containerStats, add = ContainerStatsMap::plus) }
    }.state(Section())
    private val parityHistory = section(5.minutes) { it.api.parityHistory() }
    private var lastTraffic: Pair<ServerConnection, List<NetworkInterface>>? = null
    val network = section(10.seconds) { connection ->
        connection.api.network().withRates(lastTraffic?.takeIf { it.first === connection }?.second).also { lastTraffic = connection to it }
    }
    private val ups = section(30.seconds) { it.ups() }
    private val vms = section(10.seconds) { it.api.virtualMachines() }
    private val unreadList = section(30.seconds) { it.api.notifications(archived = false) }
    private val archiveList = section(60.seconds) { it.api.notifications(archived = true) }

    val unreadCounts: StateFlow<Section<NotificationCounts>> = section(30.seconds) { it.api.unreadCounts() }

    val access: StateFlow<Access> = combine(
        permissions,
        app.map { it?.viewOnly ?: true },
        container.connection.flatMapLatest { it?.running ?: flowOf(emptySet()) },
        ::Access,
    ).state(Access())

    /** Neustart und Herunterfahren brauchen die Anmeldung als root, jetzt offen oder mit gemerktem Passwort. */
    private val powerSupported = container.connection.flatMapLatest { connection ->
        connection?.web?.signedIn?.combine(app) { signedIn, data ->
            signedIn || data?.rememberedPasswords?.contains(connection.server.id) == true
        } ?: flowOf(false)
    }

    val overview = combine(system, temperatures, storage, containers, vms) { system, temperatures, storage, containers, vms ->
        OverviewUiState(system, temperatures, storage, containers, vms)
    }.combine(access) { state, access -> state.copy(access = access) }
        .combine(powerSupported) { state, supported -> state.copy(powerSupported = supported) }
        .combine(network) { state, network -> state.copy(network = network) }
        .combine(ups) { state, ups -> state.copy(ups = ups) }.state(OverviewUiState())
    val storageScreen = combine(storage, shares, access, ::StorageUiState).state(StorageUiState())
    val parityScreen = combine(parityHistory, storage) { history, storage -> ParityUiState(history, storage.data?.parity) }.state(ParityUiState())
    private val updatesCheckedAt = app.map { data -> data?.activeServer?.let { data.updatesCheckedAt[it.id] } }
    val docker = combine(containers, containerStats, access, updatesCheckedAt, ::DockerUiState).state(DockerUiState())
    val vmScreen = combine(vms, access, ::VmsUiState).state(VmsUiState())
    val notifications = combine(unreadList, archiveList, access, ::NotificationsUiState).state(NotificationsUiState())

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

    fun containerDetail(id: String): Flow<ContainerUiState> {
        val logs = container.connection.filterNotNull().flatMapLatest { connection ->
            poll(5.seconds, refresh) { connection.api.containerLogs(id, LOG_LINES) }
        }
        return combine(containers, logs, containerStats, access) { all, log, stats, access ->
            ContainerUiState(all.data?.firstOrNull { it.id == id }, all, log, stats, access)
        }
    }

    fun refresh() {
        refresh.tryEmit(Unit)
    }

    /** Führt eine Aktion aus oder stellt zuerst die Rückfrage. */
    fun request(action: ServerAction) {
        val connection = container.connection.value ?: return
        if (!access.value.canControl(action.area)) return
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
        if (question.checking || connection == null || connection !== container.connection.value) return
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
                    combine(poll(30.seconds, refresh) { api.system() }, poll(30.seconds, refresh) { api.storage() }) { a, b ->
                        empty.copy(system = a, storage = b)
                    },
                )
            } finally {
                api.close()
            }
        }
    }

    private fun edit(block: suspend () -> Unit) {
        // Schlägt das Speichern fehl, zeigt die Oberfläche weiter den gespeicherten Stand.
        viewModelScope.launch { attempt(block) }
    }

    private fun <T> Flow<T>.state(initial: T) =
        stateIn(viewModelScope, SharingStarted.WhileSubscribed(STOP_AFTER_MILLIS), initial)

    private fun <T> section(interval: Duration, load: suspend (ServerConnection) -> T): StateFlow<Section<T>> {
        var last: Pair<ServerConnection, Section<T>>? = null
        return container.connection.flatMapLatest { connection ->
            if (connection == null) return@flatMapLatest flowOf(Section())
            // Kurz zuvor gelesene Werte bleiben beim Tabwechsel stehen, ältere werden verworfen.
            val initial = last?.takeIf { (owner, section) ->
                owner === connection && section.updatedAt?.let { between(it, Instant.now()).seconds < KEEP_SECONDS } == true
            }?.second ?: Section()
            poll(interval, refresh, initial) { load(connection) }.onEach { last = connection to it }
        }.state(Section())
    }

    private companion object {
        const val STOP_AFTER_MILLIS = 5_000L
        const val KEEP_SECONDS = 60L
        const val LOG_LINES = 300
    }
}
