// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data

import io.github.phil1998n.raidboard.domain.ApiFailure
import java.time.Instant
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.transform
import kotlinx.coroutines.launch

/** Zustand eines Datenbereichs, der unabhängig von den anderen ausfallen kann. */
data class Section<out T>(
    val data: T? = null,
    val updatedAt: Instant? = null,
    val failure: ApiFailure? = null,
    val refreshing: Boolean = false,
) {
    val isLoading: Boolean get() = data == null && failure == null

    /** Es gibt Daten, aber die letzte Abfrage schlug fehl. Sie dürfen nicht als aktuell erscheinen. */
    val isStale: Boolean get() = data != null && failure != null
}

/** Übersetzt jeden unerwarteten Fehler, damit eine einzelne Abfrage nie die App beendet. */
suspend fun <T> attempt(load: suspend () -> T): Result<T> = try {
    Result.success(load())
} catch (e: CancellationException) {
    throw e
} catch (e: ApiFailure) {
    Result.failure(e)
} catch (e: Exception) {
    Result.failure(ApiFailure.AppError(listOfNotNull(e.javaClass.simpleName, e.message).joinToString(": ")))
}

fun Result<*>.failureOrNull(): ApiFailure? = exceptionOrNull() as? ApiFailure

/**
 * Fragt regelmäßig ab, solange jemand zuhört. Nach Fehlern wachsen die Abstände bis auf eine Minute.
 * Ein Wert aus [refresh] löst sofort eine Abfrage aus.
 */
fun <T> poll(
    interval: Duration,
    refresh: Flow<Unit> = emptyFlow(),
    initial: Section<T> = Section(),
    now: () -> Instant = Instant::now,
    load: suspend () -> T,
): Flow<Section<T>> = channelFlow {
    val wake = Channel<Unit>(Channel.CONFLATED)
    launch { refresh.collect { wake.trySend(Unit) } }
    var section = initial
    var failures = 0
    while (true) {
        section = section.copy(refreshing = true)
        send(section)
        val result = attempt(load)
        section = result.fold(
            onSuccess = { failures = 0; Section(it, now()) },
            onFailure = { failures++; section.copy(failure = it as ApiFailure, refreshing = false) },
        )
        send(section)
        val wait = (interval * (1 shl failures.coerceAtMost(5))).coerceAtMost(maxOf(1.minutes, interval))
        withTimeoutOrNull(wait) { wake.receive() }
    }
}

/**
 * Fasst einen fortlaufenden Datenstrom zu einem Bereich zusammen und verbindet nach Abbrüchen neu.
 * Gibt höchstens einmal pro Sekunde einen Stand weiter.
 */
fun <T, R : Any> follow(
    start: R,
    now: () -> Instant = Instant::now,
    stream: () -> Flow<T>,
    add: (R, T) -> R,
): Flow<Section<R>> = flow {
    var section = Section<R>()
    var failures = 0
    while (true) {
        var current = start
        val failure = attempt {
            stream().collect {
                failures = 0
                current = add(current, it)
                section = Section(current, now())
                emit(section)
            }
        }.failureOrNull()
        failures++
        section = section.copy(failure = failure ?: ApiFailure.Unreachable())
        emit(section)
        delay((5.seconds * (1 shl failures.coerceAtMost(4))).coerceAtMost(1.minutes))
    }
}.conflate().transform {
    emit(it)
    delay(1.seconds)
}
