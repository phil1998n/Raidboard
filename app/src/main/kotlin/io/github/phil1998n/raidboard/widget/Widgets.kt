// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.widget

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.net.ConnectivityManager
import android.os.Build
import android.os.PersistableBundle
import android.os.SystemClock
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.data.api.DemoUnraidApi
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.store.AppData
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Server
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.distinctUntilChangedBy
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** Was ein einzelnes Widget gerade zeigt. */
sealed interface WidgetContent {
    data object Locked : WidgetContent
    data object NoServer : WidgetContent
    data object ServerRemoved : WidgetContent
    data class Values(val name: String, val data: WidgetServer, val refreshing: Boolean) : WidgetContent
}

/**
 * Holt und zeigt die Werte aller Widgets. Nur lesend, und nur über dieselbe [GraphQlUnraidApi] wie die App, also mit
 * denselben Prüfungen vor dem Schlüssel. Ein unbekanntes Zertifikat nimmt das Widget nie an.
 */
class Widgets(
    private val context: Context,
    private val container: AppContainer,
    private val store: WidgetStore,
    private val network: HomeNetwork = HomeNetwork(context.getSystemService(ConnectivityManager::class.java)),
    private val now: () -> Long = System::currentTimeMillis,
) {
    private val manager = AppWidgetManager.getInstance(context)
    private val component = ComponentName(context, ServerWidget::class.java)
    private val loading = Mutex()
    private val drawing = Mutex()
    @Volatile private var refreshing = false

    /** Geräte ohne Startbildschirm-Widgets haben keinen Manager. */
    val ids: List<Int> get() = manager?.getAppWidgetIds(component)?.toList().orEmpty()

    /** Ein Fehler hier, etwa bei vollem Speicher, darf nie die App beenden. Das Widget behält dann seinen Stand. */
    fun launch(work: suspend Widgets.() -> Unit) = container.scope.launch { attempt { work() } }

    /** Folgt Änderungen an Servern und App-Sperre. Eine neue Sperre leert die Widgets damit sofort. */
    fun watch() = launch {
        container.store.data.filterNotNull()
            .distinctUntilChangedBy { data -> Triple(data.servers.map { it.id to it.name }, data.lockEnabled, data.activeServer?.id) }
            .collect { attempt { synchronize() } }
    }

    private suspend fun app(): AppData {
        container.store.load()
        return container.store.data.filterNotNull().first()
    }

    /** Räumt auf, was zu keinem Widget oder Server mehr gehört, und zeichnet neu. */
    suspend fun synchronize() {
        val app = app()
        try {
            store.update { it.cleaned(app, ids.toSet()) }
        } finally {
            // Auch wenn das Speichern scheitert, muss eine neue Sperre die Widgets leeren.
            draw()
        }
    }

    private fun WidgetData.cleaned(app: AppData, present: Set<Int>): WidgetData {
        val lockedNow = app.lockEnabled && !locked
        val kept = widgets.filterKeys { it in present }.mapValues { (_, settings) ->
            if (lockedNow) settings.copy(showWhenLocked = false) else settings
        }
        val next = copy(locked = app.lockEnabled, widgets = kept)
        // Was kein Widget zeigen darf, bleibt auch nicht auf dem Handy liegen.
        val shown = present.mapNotNull { next.visibleServer(it, app)?.id }.toSet()
        return next.copy(servers = servers.filterKeys { it in shown })
    }

    private fun WidgetData.settings(id: Int) = widgets[id] ?: WidgetSettings()

    private fun WidgetData.server(id: Int, app: AppData): Server? = when (val chosen = settings(id).server) {
        null -> app.activeServer
        Server.DEMO_ID -> Server.demo()
        else -> app.servers.firstOrNull { it.id == chosen }
    }

    private fun WidgetData.isLocked(id: Int, app: AppData) = app.lockEnabled && !(locked && settings(id).showWhenLocked)

    private fun WidgetData.visibleServer(id: Int, app: AppData) = if (isLocked(id, app)) null else server(id, app)

    suspend fun settings(id: Int): WidgetSettings? = store.read().widgets[id]

    suspend fun configure(id: Int, settings: WidgetSettings) {
        synchronize()
        store.update { it.copy(widgets = it.widgets + (id to settings)) }
        synchronize()
        settings.server?.let(::requestRefresh)
        schedule()
    }

    suspend fun content(id: Int): WidgetContent {
        val app = app()
        val data = store.read()
        if (data.isLocked(id, app)) return WidgetContent.Locked
        val server = data.server(id, app)
            ?: return if (data.settings(id).server != null) WidgetContent.ServerRemoved else WidgetContent.NoServer
        return WidgetContent.Values(server.name, data.servers[server.id] ?: WidgetServer(), refreshing)
    }

    /** Der Server hinter einem Tipp auf das Widget. Immer einer, den die App kennt. */
    suspend fun serverOf(id: Int): Server? = store.read().visibleServer(id, app())

    suspend fun draw() = drawing.withLock {
        // Scheitert eines, kommen die übrigen trotzdem dran.
        ids.map { id -> attempt { manager?.updateAppWidget(id, widgetViews(context, id, content(id), manager.getAppWidgetOptions(id))) } }
            .forEach { it.getOrThrow() }
    }

    /**
     * Fragt jeden sichtbaren Server höchstens einmal ab. Für [asked] hat das jemand ausdrücklich verlangt, durch einen
     * Tipp auf das Widget oder durch die Arbeit in der App. Alles andere gilt als Hintergrund, auch wenn der Wunsch
     * laut [stillAsked] nicht mehr gilt.
     */
    suspend fun refresh(asked: String? = null, stillAsked: () -> Boolean = { true }) = loading.withLock {
        val app = app()
        val data = store.update { it.cleaned(app, ids.toSet()) }
        val shown = ids.mapNotNull { id -> data.visibleServer(id, app)?.let { it to data.settings(id).httpInBackground } }
        if (shown.isEmpty()) return@withLock draw()
        refreshing = true
        try {
            draw()
            val fresh = coroutineScope {
                shown.groupBy({ it.first }, { it.second }).map { (server, http) ->
                    async { server.id to load(server, server.id == asked && stillAsked(), http.any { it }, data) }
                }.awaitAll()
            }.toMap()
            store.update { old ->
                // Sperre oder Server können sich inzwischen geändert haben, das räumt synchronize() danach auf.
                old.copy(servers = old.servers + fresh.mapValues { (id, change) -> change(old.servers[id] ?: WidgetServer()) })
            }
        } finally {
            refreshing = false
            // Auch nach einem Abbruch durch Android, sonst stünde „Lädt“ bis zum nächsten Abruf da.
            withContext(NonCancellable) { synchronize() }
        }
    }

    private suspend fun load(server: Server, asked: Boolean, httpInBackground: Boolean, data: WidgetData): (WidgetServer) -> WidgetServer {
        val fingerprint = network.fingerprint(data.salt)
        val known = httpInBackground && fingerprint != null && fingerprint == data.servers[server.id]?.network
        val addresses = server.addresses.filter { asked || known || it.isEncrypted }
        // Ohne erlaubte Adresse geht gar nichts hinaus. Der alte Stand bleibt mit seiner Uhrzeit stehen.
        val local = addresses.firstOrNull() ?: return { it }
        val api = if (server.isDemo) DemoUnraidApi()
        else GraphQlUnraidApi(server.copy(local = local, remote = addresses.getOrNull(1)), container.networkGeneration)
        val result = try {
            withTimeoutOrNull(LOAD_TIMEOUT) {
                attempt { snapshotOf(api.storage(), attempt { api.temperatures() }.getOrNull().orEmpty(), now()) }
            } ?: Result.failure(ApiFailure.Timeout())
        } finally {
            (api as? GraphQlUnraidApi)?.close()
        }
        // Nur eine Antwort über http zeigt, dass der Server in diesem Netz unter seiner http-Adresse steht.
        val overHttp = (api as? GraphQlUnraidApi)?.answeredBy?.isEncrypted == false
        val home = fingerprint?.takeIf { asked && overHttp && it == network.fingerprint(data.salt) }
        return result.fold(
            { snapshot -> { old -> WidgetServer(snapshot, null, home ?: old.network) } },
            { failure -> { old -> old.copy(problem = problemOf(failure)) } },
        )
    }

    private fun problemOf(failure: Throwable) = when (failure) {
        is ApiFailure.Unreachable, is ApiFailure.Timeout, is ApiFailure.NotUnraid, is ApiFailure.TlsFailed,
        is ApiFailure.Redirected, is ApiFailure.UnencryptedPublicAddress, is ApiFailure.RateLimited,
        -> WidgetProblem.OFFLINE
        else -> WidgetProblem.CHECK_APP
    }

    /** Alle 30 Minuten, wenn ein Netz da ist und der Akku nicht zur Neige geht. Android legt das mit anderem zusammen. */
    fun schedule() {
        val jobs = context.getSystemService(JobScheduler::class.java)
        if (ids.isEmpty()) return jobs.cancel(PERIODIC_JOB)
        if (jobs.getPendingJob(PERIODIC_JOB) != null) return
        jobs.schedule(job(PERIODIC_JOB).setPeriodic(PERIOD.inWholeMilliseconds).setRequiresBatteryNotLow(true).build())
    }

    /**
     * Einmal gleich, für den Server, um den sich gerade jemand kümmert. Android darf den Auftrag verschieben, deshalb
     * gilt der Wunsch nur kurz und nur in der Verbindung, in der er entstand.
     */
    fun requestRefresh(asked: String) {
        val extras = PersistableBundle()
        network.connection?.let {
            extras.putString(ASKED, asked)
            extras.putLong(CONNECTION, it)
            extras.putLong(SINCE, SystemClock.elapsedRealtime())
        }
        val job = job(REFRESH_JOB).setExtras(extras)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) job.setExpedited(true) else job.setOverrideDeadline(0)
        context.getSystemService(JobScheduler::class.java).schedule(job.build())
    }

    /** Führt einen Auftrag von [schedule] oder [requestRefresh] aus. */
    suspend fun run(extras: PersistableBundle) = refresh(extras.getString(ASKED)) {
        extras.getLong(CONNECTION) == network.connection &&
            SystemClock.elapsedRealtime() - extras.getLong(SINCE) in 0..ASKED_FOR.inWholeMilliseconds
    }

    private fun job(id: Int) = JobInfo.Builder(id, ComponentName(context, WidgetJob::class.java)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)

    /** Tipp auf „Aktualisieren“. */
    suspend fun refreshFromTap(id: Int) {
        val server = serverOf(id) ?: return draw()
        if (network.connection != null || server.isDemo) return requestRefresh(server.id)
        store.update { it.copy(servers = it.servers + (server.id to (it.servers[server.id] ?: WidgetServer()).copy(problem = WidgetProblem.OFFLINE))) }
        draw()
    }

    /** Beim Verlassen der App, damit der Startbildschirm zeigt, was dort gerade geändert wurde. */
    fun onAppLeft() {
        if (ids.isEmpty() || network.connection == null) return
        container.store.data.value?.activeServer?.let { requestRefresh(it.id) }
    }

    companion object {
        private const val ASKED = "asked"
        private const val CONNECTION = "connection"
        private const val SINCE = "since"
        private val ASKED_FOR = 2.minutes
        internal const val PERIODIC_JOB = 1
        internal const val REFRESH_JOB = 2
        private val PERIOD = 30.minutes
        private val LOAD_TIMEOUT = 45.seconds
    }
}
