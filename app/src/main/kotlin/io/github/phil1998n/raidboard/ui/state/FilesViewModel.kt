// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.state

import androidx.lifecycle.viewModelScope
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.transfer.DownloadItem
import io.github.phil1998n.raidboard.transfer.SharedFiles
import io.github.phil1998n.raidboard.transfer.Transfers
import io.github.phil1998n.raidboard.transfer.UploadSource
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

enum class FileSort { NAME, NEWEST, LARGEST }

/** Was gerade einen Zielordner sucht. */
sealed interface Carried {
    val count: Int

    data class Moving(val paths: List<FilePath>) : Carried {
        override val count get() = paths.size
    }

    /** Aus einer anderen App geteilt. */
    class Sending(val sources: List<UploadSource>) : Carried {
        override val count get() = sources.size
    }
}

data class FilePreview(
    val path: FilePath, val sizeBytes: Long?, val isImage: Boolean,
    /** `null`, solange geladen wird. */
    val content: ByteArray? = null,
) {
    /** Bei Text wird nur der Anfang geladen. */
    val isCut: Boolean get() = !isImage && content != null && content.size >= FilesViewModel.TEXT_LIMIT
}

data class FilesUiState(
    val folder: FilePath = FilePath(),
    /** `null`, bis der Ordner einmal gelesen ist. */
    val entries: List<FileEntry>? = null,
    val failure: FileFailure? = null,
    val loading: Boolean = false,
    /** Eine Aktion am Server läuft. */
    val busy: Boolean = false,
    val sort: FileSort = FileSort.NAME,
    val query: String = "",
    /** `null` heißt: Es wird gerade nichts ausgewählt. */
    val selection: Set<String>? = null,
    val carried: Carried? = null,
    val inTrash: Boolean = false,
    val trash: List<TrashEntry>? = null,
    val preview: FilePreview? = null,
) {
    val canChange: Boolean get() = !folder.isRoot && !folder.isReadOnly
    val chosen: List<FileEntry> get() = selection?.let { names -> entries.orEmpty().filter { it.name in names } }.orEmpty()

    val shown: List<FileEntry> get() {
        val order = when (sort) {
            FileSort.NAME -> compareBy<FileEntry> { 0 }
            FileSort.NEWEST -> compareByDescending { it.modifiedAt }
            FileSort.LARGEST -> compareByDescending { it.sizeBytes ?: -1 }
        }
        return entries.orEmpty().filter { it.name.contains(query.trim(), ignoreCase = true) }
            .sortedWith(compareBy<FileEntry> { it.kind != FileEntry.Kind.FOLDER }.then(order).thenBy(NATURAL) { it.name })
    }
}

/** „Folge 2“ steht vor „Folge 10“. */
internal val NATURAL = Comparator<String> { a, b ->
    val left = PARTS.findAll(a.lowercase()).map { it.value }.toList()
    val right = PARTS.findAll(b.lowercase()).map { it.value }.toList()
    left.zip(right).firstNotNullOfOrNull { (x, y) ->
        val bothNumbers = x[0] in '0'..'9' && y[0] in '0'..'9'
        val (p, q) = x.trimStart('0') to y.trimStart('0')
        (if (bothNumbers) compareValuesBy(p, q, { it.length }, { it }) else x.compareTo(y)).takeIf { it != 0 }
    } ?: compareValues(left.size, right.size).takeIf { it != 0 } ?: a.compareTo(b)
}
private val PARTS = Regex("[0-9]+|[^0-9]+")

sealed interface FilesEvent {
    data class Failed(val failure: Throwable) : FilesEvent
    /** Bei mehreren Einträgen: was nicht ging. */
    data class Partly(val done: Int, val failed: List<String>, val failure: Throwable, val copied: Boolean = false) : FilesEvent
    data class Trashed(val count: Int) : FilesEvent
    /** [copied] ging auf ein anderes Laufwerk, das Original liegt im Papierkorb. */
    data class Moved(val count: Int, val copied: Boolean = false) : FilesEvent
    data class Restored(val path: FilePath) : FilesEvent
    data object Done : FilesEvent
    data object KeyNotInstalled : FilesEvent
    /** Der Inhalt ist kein Text. */
    data class NoPreview(val path: FilePath) : FilesEvent
}

/** Der Dateimanager für den Server, der beim Öffnen gewählt war. */
class FilesViewModel(
    connection: ServerConnection,
    private val transfers: Transfers,
    /** Verschieben und Löschen laufen auch dann zu Ende, wenn jemand die Seite verlässt. */
    private val background: CoroutineScope,
) : SshViewModel(connection.terminal) {
    val server = connection.server
    private val uiFlow = MutableStateFlow(FilesUiState())
    val ui: StateFlow<FilesUiState> = uiFlow.asStateFlow()
    private val eventChannel = Channel<FilesEvent>(Channel.UNLIMITED)
    val events: Flow<FilesEvent> = eventChannel.receiveAsFlow()

    private class Opened(val files: SharedFiles) {
        val lost = CompletableDeferred<Unit>()
    }

    private var opened: Opened? = null
    private var loading: Job? = null
    private var previewing: Job? = null
    /** Damit ein schon besuchter Ordner sofort wieder da ist. */
    private val known = mutableMapOf<FilePath, List<FileEntry>>()
    private val away = AwayLimit(viewModelScope) { opened?.lost?.complete(Unit) }

    fun left() = away.left()
    fun returned() = away.returned()

    init {
        connect()
    }

    override suspend fun open(login: TerminalLogin) {
        val current = Opened(SharedFiles(access.openFiles(login), background))
        try {
            if (keyNotInstalled(login)) eventChannel.trySend(FilesEvent.KeyNotInstalled)
            opened = current
            stateFlow.value = TerminalState.Files
            reload()
            current.lost.await()
            stateFlow.value = TerminalState.Ended()
        } finally {
            opened = null
            loading?.cancel()
            // Übertragungen halten sie bis zu ihrem Ende offen.
            current.files.release()
        }
    }

    fun reload() {
        val current = opened ?: return
        val inTrash = uiFlow.value.inTrash
        val folder = uiFlow.value.folder
        loading?.cancel()
        uiFlow.update { it.copy(loading = true) }
        loading = viewModelScope.launch {
            try {
                if (inTrash) {
                    val trash = current.files.trash().sortedByDescending { it.deletedAt }
                    uiFlow.update { it.copy(trash = trash, failure = null, loading = false) }
                } else {
                    val entries = current.files.list(folder)
                    known[folder] = entries
                    uiFlow.update { old -> old.copy(entries = entries, failure = null, loading = false, selection = old.selection?.filter { name -> entries.any { it.name == name } }?.toSet()) }
                }
            } catch (e: FileFailure) {
                if (e is FileFailure.Lost) current.lost.complete(Unit)
                uiFlow.update { it.copy(failure = e, loading = false) }
            }
        }
    }

    fun openFolder(folder: FilePath) {
        uiFlow.update { it.copy(folder = folder, entries = known[folder], failure = null, query = "", selection = null, inTrash = false) }
        reload()
    }

    /** `false`, wenn es keine Ebene mehr gibt, die sich schließen ließe. */
    fun back(): Boolean {
        val now = uiFlow.value
        when {
            now.preview != null -> closePreview()
            now.inTrash -> openFolder(now.folder)
            now.selection != null -> select(null)
            !now.folder.isRoot -> openFolder(now.folder.parent)
            else -> return false
        }
        return true
    }

    fun openTrash() {
        uiFlow.update { it.copy(inTrash = true, trash = null, failure = null, selection = null) }
        reload()
    }

    fun setSort(sort: FileSort) = uiFlow.update { it.copy(sort = sort) }
    fun setQuery(query: String) = uiFlow.update { it.copy(query = query) }
    fun select(names: Set<String>?) = uiFlow.update { it.copy(selection = names) }
    fun toggle(name: String) = uiFlow.update { old -> old.copy(selection = old.selection.orEmpty().let { if (name in it) it - name else it + name }) }
    fun carry(carried: Carried?) = uiFlow.update { it.copy(carried = carried, selection = null) }

    private fun work(action: suspend (FileSession) -> FilesEvent) {
        val current = opened ?: return
        if (uiFlow.value.busy || !current.files.retain()) return
        uiFlow.update { it.copy(busy = true) }
        background.launch {
            val event = try {
                action(current.files)
            } catch (e: FileFailure) {
                FilesEvent.Failed(e)
            } finally {
                current.files.release()
                uiFlow.update { it.copy(busy = false) }
            }
            eventChannel.trySend(event)
            viewModelScope.launch { reload() }
        }
    }

    /** Macht nach einem Fehler mit dem Rest weiter, außer die Verbindung ist weg. */
    private suspend fun <T> each(items: List<T>, name: (T) -> String, done: FilesEvent, action: suspend (T) -> Unit): FilesEvent {
        val failed = mutableListOf<String>()
        var first: FileFailure? = null
        for ((index, item) in items.withIndex()) try {
            action(item)
        } catch (e: FileFailure) {
            failed += name(item)
            first = first ?: e
            if (e is FileFailure.Lost) {
                failed += items.drop(index + 1).map(name)
                break
            }
        }
        return first?.let { if (items.size == 1) FilesEvent.Failed(it) else FilesEvent.Partly(items.size - failed.size, failed, it) } ?: done
    }

    fun createFolder(name: String) {
        val folder = uiFlow.value.folder
        work {
            it.createFolder(folder, name)
            FilesEvent.Done
        }
    }

    fun rename(path: FilePath, name: String) {
        if (name == path.name) return
        work {
            it.move(path, path.parent.child(name))
            FilesEvent.Done
        }
    }

    fun moveToTrash(paths: List<FilePath>) {
        select(null)
        work { files -> each(paths, { it.name }, FilesEvent.Trashed(paths.size)) { files.moveToTrash(it) } }
    }

    fun restore(entry: TrashEntry) = work { FilesEvent.Restored(it.restore(entry)) }

    fun deleteForever(entries: List<TrashEntry>) = work { files -> each(entries, { it.name }, FilesEvent.Done) { files.deleteForever(it) } }

    /** Legt ab, was gerade ein Ziel sucht. */
    fun drop() {
        val now = uiFlow.value
        if (!now.canChange || now.busy) return
        when (val carried = now.carried ?: return) {
            is Carried.Sending -> if (!upload(carried.sources)) return
            is Carried.Moving -> work { files ->
                var copied = false
                val event = each(carried.paths, { it.name }, FilesEvent.Moved(carried.count)) {
                    if (it.parent != now.folder && files.move(it, now.folder.child(it.name))) copied = true
                }
                when (event) {
                    is FilesEvent.Moved -> event.copy(copied = copied)
                    is FilesEvent.Partly -> event.copy(copied = copied)
                    else -> event
                }
            }
        }
        carry(null)
    }

    fun upload(sources: List<UploadSource>): Boolean {
        val current = opened ?: return false
        return transfers.upload(server.id, current.files, uiFlow.value.folder, sources) != null
    }

    fun download(items: List<DownloadItem>): Long? = opened?.let { transfers.download(server.id, it.files, items) }

    fun preview(path: FilePath, sizeBytes: Long?, isImage: Boolean) {
        val current = opened ?: return
        val preview = FilePreview(path, sizeBytes, isImage)
        uiFlow.update { it.copy(preview = preview) }
        previewing?.cancel()
        previewing = viewModelScope.launch {
            try {
                val content = current.files.readStart(path, if (isImage) IMAGE_LIMIT else TEXT_LIMIT)
                // Was eine Null enthält, ist kein Text.
                if (!isImage && content.any { it == 0.toByte() }) {
                    uiFlow.update { it.copy(preview = null) }
                    eventChannel.trySend(FilesEvent.NoPreview(path))
                } else uiFlow.update { old -> old.copy(preview = preview.copy(content = content).takeIf { old.preview?.path == path }) }
            } catch (e: FileFailure) {
                if (e is FileFailure.Lost) current.lost.complete(Unit)
                uiFlow.update { it.copy(preview = null) }
                eventChannel.trySend(FilesEvent.Failed(e))
            }
        }
    }

    fun closePreview() {
        previewing?.cancel()
        uiFlow.update { it.copy(preview = null) }
    }

    companion object {
        const val TEXT_LIMIT = 512 * 1024
        const val IMAGE_LIMIT = 25 * 1024 * 1024
    }
}
