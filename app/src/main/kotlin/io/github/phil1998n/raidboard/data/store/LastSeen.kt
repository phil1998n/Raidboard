// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

@file:UseSerializers(InstantSerializer::class)

package io.github.phil1998n.raidboard.data.store

import android.util.AtomicFile
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.*
import java.io.File
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import kotlinx.serialization.json.Json

@Serializable
data class Seen<T>(
    val value: T,
    val at: Instant,
)

@Serializable
data class Snapshot(
    val permissions: Seen<Permissions>? = null,
    val system: Seen<SystemStatus>? = null,
    val temperatures: Seen<List<TemperatureReading>?>? = null,
    val storage: Seen<StorageStatus>? = null,
    val shares: Seen<List<Share>>? = null,
    val containers: Seen<List<Container>>? = null,
    val vms: Seen<List<VirtualMachine>>? = null,
    val network: Seen<List<NetworkInterface>>? = null,
    val ups: Seen<UpsStatus?>? = null,
)

/** Ein Teil des Aufgehobenen. Meldungen und Logs gehören bewusst nicht dazu. */
class Part<T>(val read: (Snapshot) -> Seen<T>?, val write: (Snapshot, Seen<T>) -> Snapshot) {
    companion object {
        val PERMISSIONS = Part(Snapshot::permissions) { all, new -> all.copy(permissions = new) }
        val SYSTEM = Part(Snapshot::system) { all, new -> all.copy(system = new) }
        val TEMPERATURES = Part(Snapshot::temperatures) { all, new -> all.copy(temperatures = new) }
        val STORAGE = Part(Snapshot::storage) { all, new -> all.copy(storage = new) }
        val SHARES = Part(Snapshot::shares) { all, new -> all.copy(shares = new) }
        val CONTAINERS = Part(Snapshot::containers) { all, new -> all.copy(containers = new) }
        val VMS = Part(Snapshot::vms) { all, new -> all.copy(vms = new) }
        val NETWORK = Part(Snapshot::network) { all, new -> all.copy(network = new) }
        val UPS = Part(Snapshot::ups) { all, new -> all.copy(ups = new) }
    }
}

/**
 * Was jeder Server zuletzt geantwortet hat, damit die App beim Öffnen nicht leer ist. Auf der Platte liegt es nur
 * verschlüsselt, denn Plattenkennungen enthalten Seriennummern. Geht die Datei verloren, fehlt nichts Wichtiges.
 */
class LastSeen(file: File, private val cipher: SecretCipher) {
    private val file = AtomicFile(file)
    private val lock = Mutex()
    private val json = Json { ignoreUnknownKeys = true }
    private val snapshots = ConcurrentHashMap<String, Snapshot>()
    @Volatile private var loaded = false

    suspend fun load() {
        if (loaded) return
        lock.withLock {
            if (loaded) return
            withContext(Dispatchers.IO) {
                runCatching { json.decodeFromString<Map<String, Snapshot>>(cipher.decrypt(String(file.readFully()))) }
                    .getOrNull()?.forEach { (id, snapshot) -> snapshots.putIfAbsent(id, snapshot) }
            }
            loaded = true
        }
    }

    /** Leer, wenn es nichts gibt. Sonst immer [Section.outdated], denn die neue Verbindung hat noch nichts bestätigt. */
    fun <T> section(serverId: String, part: Part<T>): Section<T> {
        val seen = snapshots[serverId]?.let(part.read) ?: return Section()
        return Section(seen.value, seen.at, outdated = true)
    }

    fun <T> keep(serverId: String, part: Part<T>, section: Section<T>) {
        val at = section.updatedAt ?: return
        if (!section.isConfirmed || section.refreshing) return
        // `data` ist nach einer Antwort nur dann null, wenn T das erlaubt, etwa ohne USV.
        @Suppress("UNCHECKED_CAST")
        val seen = Seen(section.data as T, at)
        snapshots.compute(serverId) { _, old -> part.write(old ?: Snapshot(), seen) }
    }

    /** Schreibt nur [serverIds], also weder entfernte Server noch die Demo. */
    suspend fun save(serverIds: Set<String>) = lock.withLock {
        if (!loaded) return@withLock
        snapshots.keys.retainAll(serverIds + Server.DEMO_ID)
        withContext(Dispatchers.IO) {
            val wanted = snapshots.filterKeys { it in serverIds }
            if (wanted.isEmpty()) return@withContext file.delete()
            try {
                val content = cipher.encrypt(json.encodeToString(wanted)).toByteArray()
                val stream = file.startWrite()
                try {
                    stream.write(content)
                    file.finishWrite(stream)
                } catch (e: Exception) {
                    file.failWrite(stream)
                    throw e
                }
            } catch (_: Exception) {
                // Lieber nichts Gemerktes als eine alte Datei, in der noch ein entfernter Server steht.
                file.delete()
            }
        }
    }
}
