// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.background

import android.util.AtomicFile
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.Json

/** Kleiner Speicher in einer Datei. [prepare] bekommt `null`, wenn die Datei fehlt oder beschädigt ist. */
class JsonFile<T : Any>(file: File, private val serializer: KSerializer<T>, private val prepare: (T?) -> T) {
    private val file = AtomicFile(file)
    private val lock = Mutex()
    private val json = Json { ignoreUnknownKeys = true }
    private val state = MutableStateFlow<T?>(null)

    /** `null` bis zum ersten Lesen. */
    val data: StateFlow<T?> = state.asStateFlow()

    suspend fun read(): T = lock.withLock { load() }

    suspend fun update(change: (T) -> T): T = lock.withLock {
        val old = load()
        val next = change(old)
        if (next != old) withContext(Dispatchers.IO) {
            val stream = file.startWrite()
            try {
                stream.write(json.encodeToString(serializer, next).toByteArray())
                file.finishWrite(stream)
            } catch (e: Exception) {
                file.failWrite(stream)
                throw e
            }
            state.value = next
        }
        next
    }

    private suspend fun load(): T = state.value ?: withContext(Dispatchers.IO) {
        prepare(runCatching { json.decodeFromString(serializer, String(file.readFully())) }.getOrNull())
    }.also { state.value = it }
}
