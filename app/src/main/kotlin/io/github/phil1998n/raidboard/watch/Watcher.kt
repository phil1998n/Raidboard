// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.watch

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.net.ConnectivityManager
import android.os.PersistableBundle
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.background.AskedJobs
import io.github.phil1998n.raidboard.background.BackgroundAccess
import io.github.phil1998n.raidboard.background.HomeNetwork
import io.github.phil1998n.raidboard.background.HttpConsent
import io.github.phil1998n.raidboard.background.meansOffline
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.store.AppData
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.push.Push
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChangedBy
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Fragt eingeschaltete Server regelmäßig nach neuen Warnungen und Alarmen und meldet sie auf dem Handy.
 * Nur lesend und nur über [BackgroundAccess]. Ohne Zutun ist das für jeden Server aus.
 */
class Watcher(
    private val context: Context,
    private val container: AppContainer,
    private val store: WatchStore,
    network: HomeNetwork = HomeNetwork(context.getSystemService(ConnectivityManager::class.java)),
    private val notifier: WatchNotifier = WatchNotifier(context),
    private val now: () -> Long = System::currentTimeMillis,
    /** `null` ohne Sofortmeldungen. */
    private val push: () -> Push? = { null },
) {
    private val access = BackgroundAccess(network, container.networkGeneration)
    private val askedJobs = AskedJobs(context, network)
    private val checking = Mutex()

    /** `null` bis zum ersten Lesen. */
    val data: StateFlow<WatchData?> = store.data

    /** Ein Fehler hier, etwa bei vollem Speicher, darf nie die App beenden. */
    fun launch(work: suspend Watcher.() -> Unit) = container.scope.launch { attempt { work() } }

    /** Räumt nach entfernten Servern auf. Eine neue App-Sperre nimmt auch schon gezeigte Meldungen zurück. */
    fun watch() = launch {
        container.store.data.filterNotNull().distinctUntilChangedBy { data -> data.servers.map { it.id } to data.lockEnabled }.collect { app ->
            attempt {
                if (app.lockEnabled) notifier.cancelAll()
                clean(app)
                schedule()
            }
        }
    }

    private suspend fun app(): AppData {
        container.store.load()
        return container.store.data.filterNotNull().first()
    }

    private suspend fun clean(app: AppData): WatchData {
        val present = app.servers.map { it.id }.toSet()
        (store.read().servers.keys - present).forEach(notifier::cancel)
        return store.update { data -> data.copy(servers = data.servers.filterKeys { it in present }) }
    }

    fun setEnabled(server: Server, enabled: Boolean) = launch {
        store.update { data ->
            data.copy(servers = if (enabled) data.servers + (server.id to (data.servers[server.id] ?: WatchedServer())) else data.servers - server.id)
        }
        if (enabled) requestCheck(server.id) else notifier.cancel(server.id)
        schedule()
    }

    fun setHttpInBackground(server: Server, allowed: Boolean) = launch {
        store.update { it.changed(server.id) { copy(httpInBackground = allowed) } }
        // Merkt sich dabei das Netz, in dem das erlaubt ist.
        if (allowed) requestCheck(server.id)
    }

    suspend fun httpConsent(server: Server): HttpConsent? = store.read().let { data ->
        data.servers[server.id]?.takeIf { it.httpInBackground }?.httpNetwork?.let { HttpConsent(data.salt, it) }
    }

    fun sendTest() = notifier.test()

    /** Fragt jeden eingeschalteten Server einmal. Für [asked] hat das gerade jemand ausdrücklich verlangt. */
    suspend fun check(asked: String? = null, stillAsked: () -> Boolean = { true }) = checking.withLock {
        val app = app()
        val data = clean(app)
        // Was niemand sehen kann, muss auch niemand abfragen. Die Einstellungen weisen darauf hin.
        if (!notifier.allowed) return@withLock
        coroutineScope {
            app.servers.filter { it.id in data.servers }.map { server ->
                async { attempt { check(server, { server.id == asked && stillAsked() }, data) } }
            }.awaitAll()
        }.forEach { it.getOrThrow() }
    }

    private suspend fun check(server: Server, asked: () -> Boolean, data: WatchData) {
        val old = data.servers.getValue(server.id)
        val answer = access.ask(server, data.salt, asked, old.httpInBackground, old.httpNetwork) { it.alerts() } ?: return
        val unread = answer.result.getOrNull()
        val (next, events) = if (unread != null) old.answered(unread, now()) else {
            val atHome = answer.network != null && (answer.network == old.homeNetwork || answer.network == old.httpNetwork)
            old.failed(answer.result.exceptionOrNull()?.meansOffline() == true, atHome, now())
        }
        // Zwischendurch kann jemand den Server entfernt, die Überwachung aus- oder die Sperre eingeschaltet haben.
        val app = app()
        if (app.servers.none { it.id == server.id } || server.id !in store.read().servers) return
        // Erst melden, dann merken: Bricht Android hier ab, kommt eine Meldung höchstens noch einmal an, aber nie gar nicht.
        if (unread != null) notifier.keepOnly(server.id, unread.map { it.id }.toSet())
        events.forEach { event ->
            if (event !is WatchEvent.News) return@forEach notifier.show(server, event, app.lockEnabled)
            val news = push()?.unseen(server.id, event.items) ?: event.items
            if (news.isNotEmpty()) notifier.show(server, WatchEvent.News(news), app.lockEnabled)
            push()?.remember(server.id, news)
        }
        store.update { current ->
            current.changed(server.id) {
                next.copy(
                    httpInBackground = httpInBackground,
                    httpNetwork = answer.httpNetwork ?: httpNetwork,
                    homeNetwork = answer.network?.takeIf { answer.answeredBy == server.local } ?: homeNetwork,
                )
            }
        }
    }

    private fun WatchData.changed(id: String, change: WatchedServer.() -> WatchedServer) =
        servers[id]?.let { copy(servers = servers + (id to it.change())) } ?: this

    /** Alle 15 Minuten, öfter erlaubt Android es nicht. Überlebt einen Neustart des Handys. */
    private suspend fun schedule() {
        val jobs = context.getSystemService(JobScheduler::class.java)
        if (store.read().servers.isEmpty()) return jobs.cancel(PERIODIC_JOB)
        if (jobs.getPendingJob(PERIODIC_JOB) != null) return
        jobs.schedule(
            JobInfo.Builder(PERIODIC_JOB, ComponentName(context, WatchJob::class.java)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(PERIOD.inWholeMilliseconds).setPersisted(true).build(),
        )
    }

    private fun requestCheck(server: String) = askedJobs.schedule(CHECK_JOB, WatchJob::class.java, server)

    /** Führt einen Auftrag von [schedule] oder [requestCheck] aus. */
    suspend fun run(extras: PersistableBundle) = check(askedJobs.server(extras)) { askedJobs.stillAsked(extras) }

    /** Beim Verlassen der App. Für Server über http ist das ohne weitere Erlaubnis die einzige Prüfung. */
    fun onAppLeft() {
        val server = container.store.data.value?.activeServer ?: return
        if (store.data.value?.servers?.containsKey(server.id) == true && access.network.connection != null) requestCheck(server.id)
    }

    companion object {
        // 1 und 2 gehören dem Widget.
        internal const val PERIODIC_JOB = 3
        internal const val CHECK_JOB = 4
        private val PERIOD = 15.minutes
    }
}
