// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.watch

import io.github.phil1998n.raidboard.background.JsonFile
import io.github.phil1998n.raidboard.background.newSalt
import io.github.phil1998n.raidboard.domain.ServerNotification
import java.io.File
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable

enum class WatchProblem { OFFLINE, CHECK_APP }

/** Stand der Überwachung eines Servers. Enthält Kennungen der Meldungen, aber nie ihren Text. */
@Serializable
data class WatchedServer(
    /** Erlaubt Abfragen über http im Hintergrund, und auch dann nur im bekannten Netz. */
    val httpInBackground: Boolean = false,
    /** Zeitstempel der neuesten bekannten Meldung, nach der Uhr des Servers. `null` vor der ersten Prüfung. */
    val since: Long? = null,
    val seen: List<String> = emptyList(),
    /** Netz, in dem der Server auf ausdrücklichen Wunsch über http geantwortet hat, als gesalzener Hash. */
    val httpNetwork: String? = null,
    /** Netz, in dem zuletzt die Adresse für zu Hause geantwortet hat. Erlaubt nichts, sagt nur, wo ein Ausfall etwas bedeutet. */
    val homeNetwork: String? = null,
    /** Erfolglose Prüfungen nacheinander, nur im bekannten Netz gezählt. */
    val misses: Int = 0,
    val offlineReported: Boolean = false,
    val problemReported: Boolean = false,
    val checkedAt: Long? = null,
    val problem: WatchProblem? = null,
)

@Serializable
data class WatchData(val salt: String = "", val servers: Map<String, WatchedServer> = emptyMap())

sealed interface WatchEvent {
    data class News(val items: List<ServerNotification>) : WatchEvent
    data object Offline : WatchEvent
    data object Online : WatchEvent
    data object Problem : WatchEvent
}

private const val MISSES_UNTIL_OFFLINE = 2
private const val REMEMBERED = 300

/** Der neue Stand nach einer Antwort mit allen ungelesenen Warnungen und Alarmen, und was davon zu melden ist. */
internal fun WatchedServer.answered(unread: List<ServerNotification>, now: Long): Pair<WatchedServer, List<WatchEvent>> {
    val events = mutableListOf<WatchEvent>()
    if (offlineReported) events += WatchEvent.Online
    // Die erste Prüfung merkt sich nur, was schon da ist. Zurückgeholte alte Meldungen sind keine neuen.
    if (since != null) {
        val news = unread.filter { item -> item.id !in seen && item.timestamp.let { it == null || it.toEpochMilli() >= since } }
        if (news.isNotEmpty()) events += WatchEvent.News(news)
    }
    val next = copy(
        since = maxOf(since ?: 0, unread.maxOfOrNull { it.timestamp?.toEpochMilli() ?: 0 } ?: 0),
        // Eine Meldung ohne Zeitstempel darf nicht wieder als neu gelten, nur weil jemand sie kurz archiviert hatte.
        seen = (unread.map { it.id } + seen).distinct().take(maxOf(REMEMBERED, unread.size)),
        misses = 0, offlineReported = false, problemReported = false, checkedAt = now, problem = null,
    )
    return next to events
}

/** [atHome]: Hier antwortet der Server sonst. In fremden Netzen ist ein Fehler normal und keine Meldung wert. */
internal fun WatchedServer.failed(offline: Boolean, atHome: Boolean, now: Long): Pair<WatchedServer, List<WatchEvent>> {
    val next = copy(checkedAt = now, problem = if (offline) WatchProblem.OFFLINE else WatchProblem.CHECK_APP)
    if (!atHome) return next to emptyList()
    if (!offline) return next.copy(problemReported = true, misses = 0) to if (problemReported) emptyList() else listOf(WatchEvent.Problem)
    val missed = (misses + 1).coerceAtMost(MISSES_UNTIL_OFFLINE)
    val report = missed == MISSES_UNTIL_OFFLINE && !offlineReported
    return next.copy(misses = missed, offlineReported = offlineReported || report) to if (report) listOf(WatchEvent.Offline) else emptyList()
}

class WatchStore(file: File) {
    private val file = JsonFile(file, WatchData.serializer()) { stored ->
        (stored ?: WatchData()).let { it.copy(salt = it.salt.ifEmpty { newSalt() }) }
    }

    val data: StateFlow<WatchData?> = this.file.data

    suspend fun read(): WatchData = file.read()

    suspend fun update(change: (WatchData) -> WatchData): WatchData = file.update(change)
}
