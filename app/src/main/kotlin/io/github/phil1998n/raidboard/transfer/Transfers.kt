// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.transfer

import io.github.phil1998n.raidboard.domain.FileFailure
import io.github.phil1998n.raidboard.domain.FilePath
import io.github.phil1998n.raidboard.domain.FileSession
import java.io.FileNotFoundException
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** Hält die Verbindung offen, solange Seite oder Übertragungen sie brauchen. */
class SharedFiles(private val files: FileSession, private val scope: CoroutineScope) : FileSession by files {
    private val users = AtomicInteger(1)

    /** `false`, wenn sie schon geschlossen ist. */
    fun retain(): Boolean = users.getAndUpdate { if (it > 0) it + 1 else 0 } > 0

    fun release() {
        if (users.decrementAndGet() == 0) scope.launch { files.close() }
    }

    override suspend fun close() = release()
}

/** Eine Datei auf dem Handy, die hochgeladen wird. [open] läuft erst, wenn sie an der Reihe ist. */
class UploadSource(
    val name: String,
    val sizeBytes: Long?,
    /** Adresse bei der anderen App. Der laufende Auftrag hält das Recht daran fest, auch wenn Raidboard geschlossen wird. */
    val uri: String? = null,
    val open: () -> InputStream?,
)

/** Eine Datei vom Server. [discard] räumt weg, was bei Abbruch oder Fehler unvollständig liegen bliebe. */
class DownloadItem(
    val file: FilePath,
    val sizeBytes: Long?,
    val uri: String? = null,
    val discard: () -> Unit = {},
    val open: () -> OutputStream?,
)

data class Transfer(
    val id: Long,
    val serverId: String,
    val upload: Boolean,
    /** Ziel beim Hochladen. */
    val folder: FilePath?,
    val count: Int,
    /** Die laufende Datei, ab null gezählt. */
    val index: Int = 0,
    val name: String = "",
    val doneBytes: Long = 0,
    /** `null`, wenn eine App ihre Größe nicht nennt. */
    val totalBytes: Long? = null,
    val uris: List<String> = emptyList(),
) {
    val fraction: Float? get() = totalBytes?.takeIf { it > 0 }?.let { (doneBytes.toFloat() / it).coerceIn(0f, 1f) }
}

data class TransferResult(
    val id: Long, val serverId: String, val upload: Boolean, val folder: FilePath?, val done: Int, val failed: List<String>, val failure: Throwable?, val cancelled: Boolean,
)

/** Überträgt nacheinander und unabhängig vom sichtbaren Bildschirm. */
class Transfers(private val scope: CoroutineScope, private val isViewOnly: () -> Boolean = { false }) {
    private class Batch(val transfer: Transfer, val session: SharedFiles, val names: List<String>, val run: suspend (Int, (Long) -> Unit) -> Unit, val sizes: List<Long?>) {
        var job: Job? = null
    }

    private val turn = Mutex()
    private val batches = MutableStateFlow<List<Batch>>(emptyList())
    private val activeFlow = MutableStateFlow<List<Transfer>>(emptyList())
    private val currentFlow = MutableStateFlow<Transfer?>(null)
    private val resultFlow = MutableSharedFlow<TransferResult>(extraBufferCapacity = 16)
    private val ids = java.util.concurrent.atomic.AtomicLong()

    /** Was gerade läuft. */
    val current: StateFlow<Transfer?> = currentFlow.asStateFlow()
    /** Auch was noch wartet, ohne Fortschritt. */
    val active: StateFlow<List<Transfer>> = activeFlow.asStateFlow()
    val results: SharedFlow<TransferResult> = resultFlow.asSharedFlow()

    fun upload(serverId: String, session: SharedFiles, folder: FilePath, sources: List<UploadSource>): Long? = start(
        serverId, session, folder, sources.map { it.name }, sources.map { it.sizeBytes }, sources.mapNotNull { it.uri },
    ) { index, onProgress ->
        val source = sources[index]
        withContext(Dispatchers.IO) { source.open() ?: throw FileNotFoundException() }.use { session.upload(folder, source.name, it, onProgress) }
    }

    fun download(serverId: String, session: SharedFiles, items: List<DownloadItem>): Long? = start(
        serverId, session, null, items.map { it.file.name }, items.map { it.sizeBytes }, items.mapNotNull { it.uri },
    ) { index, onProgress ->
        val item = items[index]
        try {
            withContext(Dispatchers.IO) { item.open() ?: throw FileNotFoundException() }.use { target -> session.download(item.file, target) { done, _ -> onProgress(done) } }
        } catch (e: Throwable) {
            withContext(NonCancellable + Dispatchers.IO) { runCatching { item.discard() } }
            throw e
        }
    }

    @OptIn(DelicateCoroutinesApi::class, ExperimentalCoroutinesApi::class)
    private fun start(
        serverId: String, session: SharedFiles, folder: FilePath?, names: List<String>, sizes: List<Long?>, uris: List<String>,
        run: suspend (Int, (Long) -> Unit) -> Unit,
    ): Long? {
        if (names.isEmpty() || !session.retain()) return null
        val total = if (null in sizes) null else sizes.sumOf { it ?: 0 }
        val batch = Batch(Transfer(ids.incrementAndGet(), serverId, folder != null, folder, names.size, name = names.first(), totalBytes = total, uris = uris), session, names, run, sizes)
        batches.update { it + batch }
        activeFlow.update { it + batch.transfer }
        currentFlow.update { it ?: batch.transfer }
        // Auch wenn vorher schon abgebrochen wurde, muss work() aufräumen.
        batch.job = scope.launch(start = CoroutineStart.ATOMIC) { work(batch) }
        return batch.transfer.id
    }

    private suspend fun work(batch: Batch) {
        val failed = mutableListOf<String>()
        var failure: Throwable? = null
        var done = 0
        var finished = false
        try {
            turn.withLock {
                var before = 0L
                for (index in batch.names.indices) {
                    val name = batch.names[index]
                    val start = batch.transfer.copy(index = index, name = name, doneBytes = before)
                    currentFlow.value = start
                    try {
                        if (isViewOnly()) throw FileFailure.Protected()
                        batch.run(index) { bytes -> currentFlow.value = start.copy(doneBytes = before + bytes) }
                        done++
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        failed += name
                        failure = failure ?: e
                        // Ohne Verbindung oder Platz scheitert auch alles Weitere.
                        if (e is FileFailure.Lost || e is FileFailure.NoSpace || e is FileFailure.Protected || e is FileFailure.NotMounted) {
                            failed += batch.names.drop(index + 1)
                            break
                        }
                    }
                    before += batch.sizes[index] ?: 0
                }
                finished = true
            }
        } finally {
            batches.update { it - batch }
            activeFlow.update { old -> old.filterNot { it.id == batch.transfer.id } }
            currentFlow.value = batches.value.firstOrNull()?.transfer
            batch.session.release()
            val transfer = batch.transfer
            resultFlow.tryEmit(TransferResult(transfer.id, transfer.serverId, transfer.upload, transfer.folder, done, failed, failure, cancelled = !finished))
        }
    }

    fun cancel(id: Long) = batches.value.filter { it.transfer.id == id }.forEach { it.job?.cancel() }

    /** Bricht alles ab, auch was noch wartet. Schon Übertragenes bleibt. */
    fun cancel() = batches.value.forEach { it.job?.cancel() }

    fun cancelFor(serverId: String) = batches.value.filter { it.transfer.serverId == serverId }.forEach { it.job?.cancel() }
}
