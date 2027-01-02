// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.background

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import android.os.SystemClock
import io.github.phil1998n.raidboard.data.api.DemoUnraidApi
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.UnraidApi
import java.security.SecureRandom
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Job
import kotlinx.coroutines.withTimeoutOrNull

/** Im Netz [network], ein Hash mit [salt], darf Raidboard einen Server auch im Hintergrund über http fragen. */
class HttpConsent(val salt: String, val network: String)

/** Antwort oder Fehler einer Abfrage ohne offene App. */
class BackgroundAnswer<T>(
    val result: Result<T>,
    /** `null` beim Demo-Server und wenn niemand antwortete. */
    val answeredBy: ServerAddress?,
    /** Netz während der ganzen Abfrage. `null`, wenn es unbekannt ist oder gewechselt hat. */
    val network: String?,
    /**
     * Netz, in dem der Server auf ausdrücklichen Wunsch unter seiner http-Adresse geantwortet hat. Nur dieses darf als
     * Freigabe für spätere Abfragen über http gelten.
     */
    val httpNetwork: String?,
)

/**
 * Der einzige Weg, auf dem Widgets und Benachrichtigungen einen Server fragen: über dieselbe [GraphQlUnraidApi] wie die
 * App, also mit denselben Prüfungen vor dem Schlüssel. Ein unbekanntes Zertifikat wird nie angenommen.
 */
class BackgroundAccess(val network: HomeNetwork, private val networkGeneration: () -> Int) {
    /**
     * [asked]: Jemand hat genau das gerade verlangt, hier und in diesem Netz. Sonst geht der Schlüssel nur mit [httpAllowed] über http, und auch
     * dann nur in dem Netz [httpNetwork]. Wechselt das Netz während der Abfrage, geht nichts mehr über http hinaus.
     * `null` heißt: Keine Adresse ist erlaubt, es ging gar nichts hinaus.
     */
    suspend fun <T> ask(
        server: Server, salt: String, asked: () -> Boolean, httpAllowed: Boolean, httpNetwork: String?, work: suspend (UnraidApi) -> T,
    ): BackgroundAnswer<T>? {
        // Vor allen Prüfungen gelesen: Was sie ergeben, gilt nur für dieses Netz.
        val generation = networkGeneration()
        val wanted = asked()
        val before = network.fingerprint(salt)
        val known = httpAllowed && before != null && before == httpNetwork
        val addresses = server.addresses.filter { wanted || known || it.isEncrypted }
        val local = addresses.firstOrNull() ?: return null
        val api = if (server.isDemo) DemoUnraidApi() else GraphQlUnraidApi(server.copy(local = local, remote = addresses.getOrNull(1)), networkGeneration, onlyInNetwork = generation)
        val result = try {
            withTimeoutOrNull(LOAD_TIMEOUT) { attempt { work(api) } } ?: Result.failure(ApiFailure.Timeout())
        } finally {
            (api as? GraphQlUnraidApi)?.close()
        }
        val answeredBy = (api as? GraphQlUnraidApi)?.answeredBy
        val same = before?.takeIf { it == network.fingerprint(salt) }
        return BackgroundAnswer(result, answeredBy, same, same?.takeIf { wanted && answeredBy?.isEncrypted == false })
    }

    private companion object {
        val LOAD_TIMEOUT = 45.seconds
    }
}

/** Fehler, die nur sagen, dass der Server gerade nicht zu erreichen ist. Alles andere muss sich jemand in der App ansehen. */
internal fun Throwable.meansOffline() = when (this) {
    is ApiFailure.Unreachable, is ApiFailure.Timeout, is ApiFailure.NotUnraid, is ApiFailure.TlsFailed,
    is ApiFailure.Redirected, is ApiFailure.UnencryptedPublicAddress, is ApiFailure.RateLimited,
    -> true
    else -> false
}

internal fun newSalt() = ByteArray(16).also(SecureRandom()::nextBytes).joinToString("") { "%02x".format(it) }

/**
 * Aufträge, die jemand ausdrücklich verlangt hat. Android darf sie verschieben, deshalb gilt der Wunsch nur kurz und
 * nur in der Verbindung, in der er entstand.
 */
internal class AskedJobs(private val context: Context, private val network: HomeNetwork) {
    fun schedule(id: Int, service: Class<out JobService>, server: String) {
        val extras = PersistableBundle()
        network.connection?.let {
            extras.putString(ASKED, server)
            extras.putLong(CONNECTION, it)
            extras.putLong(SINCE, SystemClock.elapsedRealtime())
        }
        val job = JobInfo.Builder(id, ComponentName(context, service)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setExtras(extras)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) job.setExpedited(true) else job.setOverrideDeadline(0)
        context.getSystemService(JobScheduler::class.java).schedule(job.build())
    }

    fun server(extras: PersistableBundle): String? = extras.getString(ASKED)

    fun stillAsked(extras: PersistableBundle) = extras.getLong(CONNECTION) == network.connection &&
        SystemClock.elapsedRealtime() - extras.getLong(SINCE) in 0..ASKED_FOR.inWholeMilliseconds

    private companion object {
        const val ASKED = "asked"
        const val CONNECTION = "connection"
        const val SINCE = "since"
        val ASKED_FOR = 2.minutes
    }
}

/** Führt Aufträge als Coroutine aus. */
abstract class CoroutineJobService(private val askedJob: Int) : JobService() {
    private val running = mutableMapOf<Int, Job>()

    /** Muss [finished] in jedem Fall aufrufen, auch nach einem Abbruch. */
    protected abstract fun start(extras: PersistableBundle, finished: () -> Unit): Job

    override fun onStartJob(params: JobParameters): Boolean {
        running[params.jobId] = start(params.extras) { jobFinished(params, false) }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        running.remove(params.jobId)?.cancel()
        // Ein verlangter Abruf läuft später noch einmal an, dann meist nur noch als Hintergrund. Der regelmäßige kommt von selbst wieder.
        return params.jobId == askedJob
    }
}
