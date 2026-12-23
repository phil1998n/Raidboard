// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.state

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.failureOrNull
import io.github.phil1998n.raidboard.domain.*
import java.io.OutputStream
import java.time.Instant
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class ShareUiState(
    val isNew: Boolean,
    val loading: Boolean = true,
    /** Gelesener Stand, `null` bei einer neuen Freigabe. */
    val original: ShareSettings? = null,
    val draft: ShareSettings? = null,
    val originalExport: ShareExport? = null,
    val draftExport: ShareExport? = null,
    val storage: StorageStatus? = null,
    val existingNames: Set<String> = emptySet(),
    val saving: Boolean = false,
    val saved: Boolean = false,
    /** Beim Laden steht dann noch kein [draft] da. */
    val failure: ApiFailure? = null,
) {
    val pools: List<String> get() = storage?.pools.orEmpty().map { it.name }.filter(ShareRules::isPool)
    val changed: Boolean get() = draft != original || draftExport != originalExport
    val nameProblem: ShareRules.NameProblem? get() = if (isNew) draft?.let { ShareRules.check(it.name, existingNames, pools) } else null
}

/** Bearbeitet eine Freigabe des Servers, der beim Öffnen gewählt war. */
class ShareViewModel(private val connection: ServerConnection, private val name: String?) : ViewModel() {
    private val stateFlow = MutableStateFlow(ShareUiState(isNew = name == null))
    val state: StateFlow<ShareUiState> = stateFlow.asStateFlow()

    init {
        load()
    }

    fun load() {
        stateFlow.value = ShareUiState(isNew = name == null)
        viewModelScope.launch {
            val result = attempt {
                val storage = connection.api.storage()
                if (name == null) {
                    // Prüft die Anmeldung, bevor jemand alles ausfüllt.
                    connection.web.requireSignIn()
                    val names = connection.api.shares().mapTo(mutableSetOf()) { it.name }
                    val draft = ShareSettings("", primaryPool = null).withDefaultFloor(storage)
                    ShareUiState(true, false, null, draft, storage = storage, existingNames = names)
                } else {
                    val share = connection.web.share(name)
                    val export = connection.web.shareExport(name)
                    ShareUiState(false, false, share, share, export, export, storage)
                }
            }
            stateFlow.update { result.getOrNull() ?: it.copy(loading = false, failure = result.failureOrNull()) }
        }
    }

    fun edit(change: (ShareSettings) -> ShareSettings) = stateFlow.update { state ->
        val old = state.draft ?: return@update state
        var new = change(old)
        // Wie in Unraid: Ein anderer Speicher braucht eine neue Untergrenze.
        if (new.primaryPool != old.primaryPool && state.storage != null) new = new.withDefaultFloor(state.storage)
        state.copy(draft = new, failure = null)
    }

    fun editExport(change: (ShareExport) -> ShareExport) = stateFlow.update { it.copy(draftExport = it.draftExport?.let(change), failure = null) }

    fun save() {
        val state = stateFlow.value
        val draft = state.draft ?: return
        if (state.saving || !state.changed || state.nameProblem != null) return
        stateFlow.value = state.copy(saving = true, failure = null)
        viewModelScope.launch {
            var current = state
            val failure = attempt {
                if (draft != state.original) {
                    connection.web.saveShare(state.original, draft)
                    current = current.copy(original = draft)
                }
                val export = state.draftExport
                if (export != null && state.originalExport != null && export != state.originalExport) {
                    connection.web.saveShareExport(draft.name, state.originalExport, export)
                    current = current.copy(originalExport = export)
                }
            }.failureOrNull()
            stateFlow.value = current.copy(saving = false, saved = failure == null, failure = failure)
        }
    }
}

/** Regeln aus ShareEdit.page von Unraid 7.4.1. */
object ShareRules {
    enum class NameProblem { EMPTY, INVALID, TAKEN }

    private val NAME = Regex("[A-Za-z][A-Za-z0-9._-]{0,39}")
    private val RESERVED = Regex("disks?|user0?|disk\\d+|parity\\d*|flash|boot|remotes|rootshare|addons|homes|global|printers", RegexOption.IGNORE_CASE)

    fun check(name: String, existing: Set<String>, pools: List<String>): NameProblem? = when {
        name.isEmpty() -> NameProblem.EMPTY
        !NAME.matches(name) || name.endsWith('.') || RESERVED.matches(name) -> NameProblem.INVALID
        (existing + pools).any { it.equals(name, ignoreCase = true) } -> NameProblem.TAKEN
        else -> null
    }

    /** Weitere Laufwerke eines Pools heißen wie er, mit Nummer. Unterpools enthalten eine Tilde. */
    fun isPool(name: String) = name.isNotEmpty() && !name.last().isDigit() && '~' !in name

    /** Anführungszeichen und Rückstriche würden Unraids Einstellungsdatei beschädigen. */
    fun comment(text: String) = text.filterNot { it == '"' || it == '\\' || it.isISOControl() }.take(256)
}

/** 10 % des Speichers, höchstens 90 % des freien Platzes. So rechnet auch die Weboberfläche. */
internal fun ShareSettings.withDefaultFloor(storage: StorageStatus): ShareSettings {
    fun Disk.size() = if (usedBytes != null && freeBytes != null) usedBytes + freeBytes else sizeBytes ?: 0
    val pool = primaryPool?.let { name -> storage.pools.firstOrNull { it.name == name } }
    val disks = if (primaryPool == null) storage.disks.filter { it.size() > 0 } else listOfNotNull(pool)
    val size = disks.minOfOrNull { it.size() } ?: 0
    val free = disks.maxOfOrNull { it.freeBytes ?: 0 } ?: 0
    val floor = (size / 10).let { if (it < free) it else free / 10 * 9 }
    return copy(floorKilobytes = floor / 1000)
}

sealed interface WebUiState {
    data object Loading : WebUiState
    /** Jede neue Anmeldung ergibt ein neues Objekt, die Seite lädt dann erneut. */
    class Ready(val session: BrowserSession, val networkGeneration: Int) : WebUiState
    data class Failed(val failure: ApiFailure) : WebUiState
}

/** Sitzung der eingebetteten Weboberfläche. */
class WebUiViewModel(private val connection: ServerConnection, private val networkGeneration: () -> Int) : ViewModel() {
    val serverName = connection.server.name
    private val stateFlow = MutableStateFlow<WebUiState>(WebUiState.Loading)
    val state: StateFlow<WebUiState> = stateFlow.asStateFlow()
    private var renewedAt = 0L

    init {
        load()
    }

    fun load() {
        stateFlow.value = WebUiState.Loading
        viewModelScope.launch {
            val network = networkGeneration()
            val result = attempt { connection.web.browserSession() }
            stateFlow.value = result.fold({ WebUiState.Ready(it, network) }, { WebUiState.Failed(result.failureOrNull() ?: ApiFailure.NotUnraid()) })
        }
    }

    /** Unraid hat die Sitzung beendet. Zweimal kurz nacheinander heißt, dass eine neue Anmeldung nichts ändert. */
    fun sessionExpired() {
        val now = System.nanoTime() / 1_000_000
        val tooSoon = renewedAt != 0L && now - renewedAt < 10_000
        renewedAt = now
        if (tooSoon) stateFlow.value = WebUiState.Failed(ApiFailure.SignInRequired()) else load()
    }

    suspend fun download(url: String, target: OutputStream): ApiFailure? = attempt { connection.web.download(url, target) }.failureOrNull()
}

/** SMART-Werte eines Laufwerks. Sie ändern sich langsam, deshalb wird nur beim Öffnen und auf Wunsch gelesen. */
class SmartViewModel(private val connection: ServerConnection, private val disk: String, private val device: String) : ViewModel() {
    private val stateFlow = MutableStateFlow(Section<SmartReport>())
    val report: StateFlow<Section<SmartReport>> = stateFlow.asStateFlow()
    private var job: Job? = null

    init {
        load()
    }

    fun load() {
        job?.cancel()
        stateFlow.update { it.copy(refreshing = true, failure = null) }
        job = viewModelScope.launch {
            val result = attempt { connection.web.smart(disk, device) }
            stateFlow.update { old -> result.fold({ Section(it, Instant.now()) }, { old.copy(failure = it as ApiFailure, refreshing = false) }) }
        }
    }
}
