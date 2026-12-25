// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.store

import android.util.AtomicFile
import io.github.phil1998n.raidboard.data.ssh.SshSettingsStore
import io.github.phil1998n.raidboard.data.web.PasswordStore
import io.github.phil1998n.raidboard.domain.MacAddress
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.SshSettings
import io.github.phil1998n.raidboard.domain.WakeSettings
import java.io.File
import java.io.FileNotFoundException
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** Bereiche, die sich aus der unteren Leiste ausblenden lassen. Die Übersicht bleibt immer. */
enum class NavigationArea { STORAGE, DOCKER, VMS, ADMIN }

/** Teile der Übersicht in ihrer üblichen Reihenfolge. */
enum class OverviewArea {
    SERVER, STATUS, USAGE, PARITY, COUNTS, NETWORK, UPS, TEMPERATURES, HARDWARE, PLANS;

    companion object {
        /** Ergänzt [names] um alles, was darin fehlt, jeweils hinter seinem üblichen Vorgänger. So taucht auch auf, was erst
         * eine spätere Fassung mitbringt. */
        fun ordered(names: List<String>): List<OverviewArea> {
            val order = names.mapNotNull { name -> entries.firstOrNull { it.name == name } }.distinct().toMutableList()
            entries.forEachIndexed { index, area ->
                if (area !in order) order.add(if (index == 0) 0 else order.indexOf(entries[index - 1]) + 1, area)
            }
            return order
        }
    }
}

data class AppData(
    val servers: List<Server> = emptyList(),
    val activeServerId: String? = null,
    val lockEnabled: Boolean = false,
    /** Blendet alle Aktionen aus, auch wenn der Schlüssel sie erlaubt. */
    val viewOnly: Boolean = false,
    val hiddenAreas: Set<NavigationArea> = emptySet(),
    /** Enthält immer alle Teile, auch die ausgeblendeten. */
    val overviewOrder: List<OverviewArea> = OverviewArea.entries,
    val hiddenOverview: Set<OverviewArea> = emptySet(),
    /** Server, für die ein root-Passwort gemerkt ist. */
    val rememberedPasswords: Set<String> = emptySet(),
    /** SSH-Zugang je Server. */
    val ssh: Map<String, SshSettings> = emptyMap(),
    /** Letzte erfolgreiche Suche nach Container-Updates je Server, von diesem Handy aus. */
    val updatesCheckedAt: Map<String, Instant> = emptyMap(),
    /** Womit sich ein ausgeschalteter Server wecken lässt. */
    val wake: Map<String, WakeSettings> = emptyMap(),
    /** Angeheftete Container je Server nach Namen: Bei einem Update bekommt der Container eine neue Kennung. */
    val pinned: Map<String, Set<String>> = emptyMap(),
) {
    val activeServer: Server?
        get() = if (activeServerId == Server.DEMO_ID) Server.demo()
        else servers.firstOrNull { it.id == activeServerId } ?: servers.firstOrNull()
}

@Serializable
private data class StoredAddress(val url: String, val pin: String? = null)

@Serializable
private data class StoredSsh(val port: Int, val hostKey: String? = null, val keyInstalled: Boolean = false)

@Serializable
private data class StoredWake(val addresses: List<String> = emptyList(), val manual: Boolean = false)

@Serializable
private data class StoredServer(
    val id: String,
    val name: String,
    val local: StoredAddress,
    val remote: StoredAddress? = null,
    @SerialName("key") val encryptedKey: String,
    @SerialName("password") val encryptedPassword: String? = null,
    val ssh: StoredSsh? = null,
    val updatesChecked: Long? = null,
    val wake: StoredWake? = null,
)

@Serializable
private data class StoredData(
    val servers: List<StoredServer> = emptyList(),
    val active: String? = null,
    val lock: Boolean = false,
    val viewOnly: Boolean = false,
    /** Als Text, damit ein unbekannter Name die Datei nicht unlesbar macht. */
    val hiddenAreas: Set<String> = emptySet(),
    val overviewOrder: List<String> = emptyList(),
    val hiddenOverview: Set<String> = emptySet(),
    val pinned: Map<String, Set<String>> = emptyMap(),
)

/** Server und Einstellungen in einer Datei. API-Schlüssel und Passwörter stehen darin nur verschlüsselt. */
class AppStore(file: File, private val cipher: SecretCipher) {
    private val damaged = File(file.path + ".damaged")
    private val file = AtomicFile(file)
    private val lock = Mutex()
    private val json = Json { ignoreUnknownKeys = true }
    private var stored = StoredData()
    private val state = MutableStateFlow<AppData?>(null)

    /** `null`, bis die Datei gelesen ist. */
    val data: StateFlow<AppData?> = state.asStateFlow()

    suspend fun load() = lock.withLock {
        if (state.value != null) return@withLock
        withContext(Dispatchers.IO) {
            stored = try {
                json.decodeFromString(String(file.readFully()))
            } catch (_: FileNotFoundException) {
                StoredData()
            } catch (_: Exception) {
                // Beschädigt oder unlesbar: beiseitelegen, damit die App startet und nichts überschrieben wird.
                file.baseFile.renameTo(damaged)
                StoredData()
            }
            state.value = stored.toAppData()
        }
    }

    suspend fun saveServer(server: Server, activate: Boolean = false) = update { old ->
        val previous = old.servers.firstOrNull { it.id == server.id }
        val known = previous?.encryptedKey
        val unchanged = known != null && state.value?.servers?.any { it.id == server.id && it.apiKey == server.apiKey } == true
        val key = (if (unchanged) known else server.apiKey?.let(cipher::encrypt) ?: known)
            ?: error("server without key")
        // An ein neues Ziel ginge das gemerkte Passwort sonst ohne Rückfrage.
        val trusted = listOfNotNull(previous?.local, previous?.remote)
        val password = previous?.encryptedPassword?.takeIf { listOfNotNull(server.local, server.remote).all { it.store() in trusted } }
        val entry = StoredServer(server.id, server.name, server.local.store(), server.remote?.store(), key, password, previous?.ssh, previous?.updatesChecked, previous?.wake)
        val index = old.servers.indexOfFirst { it.id == server.id }
        old.copy(
            servers = if (index < 0) old.servers + entry else old.servers.toMutableList().also { it[index] = entry },
            active = if (activate) server.id else old.active,
        )
    }

    suspend fun removeServer(id: String) {
        update { old ->
            old.copy(
                servers = old.servers.filterNot { it.id == id },
                active = old.active.takeUnless { it == id },
                pinned = old.pinned - id,
            )
        }
        // Wer einen Server entfernt, erwartet, dass auch in der beiseitegelegten Datei kein Schlüssel bleibt.
        withContext(Dispatchers.IO) { damaged.delete() }
    }

    /** Das gemerkte root-Passwort steht bewusst nicht in [AppData]. */
    fun passwords(serverId: String) = object : PasswordStore {
        override suspend fun read(): String? = withContext(Dispatchers.IO) {
            lock.withLock { stored.servers.firstOrNull { it.id == serverId }?.encryptedPassword }
                ?.let { runCatching { cipher.decrypt(it) }.getOrNull() }
        }

        override suspend fun write(password: String?) {
            if (password == null && state.value?.rememberedPasswords?.contains(serverId) != true) return
            update { old ->
                old.copy(servers = old.servers.map { if (it.id == serverId) it.copy(encryptedPassword = password?.let(cipher::encrypt)) else it })
            }
        }
    }

    fun sshSettings(serverId: String) = object : SshSettingsStore {
        override suspend fun read(): SshSettings {
            load()
            return state.value?.ssh?.get(serverId) ?: SshSettings()
        }

        override suspend fun write(settings: SshSettings) = update { old ->
            val ssh = StoredSsh(settings.port, settings.hostKey, settings.keyInstalled)
            old.copy(servers = old.servers.map { if (it.id == serverId) it.copy(ssh = ssh) else it })
        }
    }

    suspend fun setUpdatesChecked(serverId: String, at: Instant) = update { old ->
        old.copy(servers = old.servers.map { if (it.id == serverId) it.copy(updatesChecked = at.toEpochMilli()) else it })
    }

    suspend fun setWake(serverId: String, wake: WakeSettings) = update { old ->
        val stored = StoredWake(wake.addresses.map { it.toString() }, wake.manual)
        old.copy(servers = old.servers.map { if (it.id == serverId) it.copy(wake = stored) else it })
    }

    /** Merkt sich, was der laufende Server meldet, denn ausgeschaltet kann er es nicht mehr sagen. */
    suspend fun learnWake(serverId: String, addresses: List<MacAddress>) {
        val known = state.value?.takeIf { data -> data.servers.any { it.id == serverId } }?.wake?.get(serverId) ?: return
        if (addresses.isNotEmpty() && !known.manual && known.addresses != addresses) setWake(serverId, WakeSettings(addresses))
    }

    suspend fun activate(id: String?) = update { it.copy(active = id) }

    suspend fun setLockEnabled(enabled: Boolean) = update { it.copy(lock = enabled) }

    suspend fun setViewOnly(enabled: Boolean) = update { it.copy(viewOnly = enabled) }

    suspend fun setAreaVisible(area: NavigationArea, visible: Boolean) =
        update { it.copy(hiddenAreas = if (visible) it.hiddenAreas - area.name else it.hiddenAreas + area.name) }

    suspend fun setPinned(serverId: String, container: String, pinned: Boolean) = update { old ->
        val names = old.pinned[serverId].orEmpty().let { if (pinned) it + container else it - container }
        old.copy(pinned = if (names.isEmpty()) old.pinned - serverId else old.pinned + (serverId to names))
    }

    suspend fun setOverviewOrder(order: List<OverviewArea>) = update { old -> old.copy(overviewOrder = order.map { it.name }) }

    suspend fun setOverviewVisible(area: OverviewArea, visible: Boolean) =
        update { it.copy(hiddenOverview = if (visible) it.hiddenOverview - area.name else it.hiddenOverview + area.name) }

    suspend fun resetOverview() = update { it.copy(overviewOrder = emptyList(), hiddenOverview = emptySet()) }

    private suspend fun update(change: (StoredData) -> StoredData) {
        load()
        lock.withLock {
            withContext(Dispatchers.IO) {
                val next = change(stored)
                val stream = file.startWrite()
                try {
                    stream.write(json.encodeToString(next).toByteArray())
                    file.finishWrite(stream)
                } catch (e: Exception) {
                    file.failWrite(stream)
                    throw e
                }
                stored = next
                state.value = next.toAppData()
            }
        }
    }

    private fun ServerAddress.store() = StoredAddress(url, pinnedCertificate)
    private fun StoredAddress.toDomain() = ServerAddress(url, pin)

    private fun StoredData.toAppData() = AppData(
        servers = servers.map {
            Server(
                id = it.id,
                name = it.name,
                local = it.local.toDomain(),
                remote = it.remote?.toDomain(),
                apiKey = runCatching { cipher.decrypt(it.encryptedKey) }.getOrNull(),
            )
        },
        activeServerId = active,
        lockEnabled = lock,
        viewOnly = viewOnly,
        hiddenAreas = NavigationArea.entries.filter { it.name in hiddenAreas }.toSet(),
        overviewOrder = OverviewArea.ordered(overviewOrder),
        hiddenOverview = OverviewArea.entries.filter { it.name in hiddenOverview }.toSet(),
        pinned = pinned,
        ssh = servers.associate { server ->
            server.id to (server.ssh?.let { SshSettings(it.port, it.hostKey, it.keyInstalled) } ?: SshSettings())
        },
        updatesCheckedAt = servers.mapNotNull { server -> server.updatesChecked?.let { server.id to Instant.ofEpochMilli(it) } }.toMap(),
        wake = servers.associate { server ->
            server.id to (server.wake?.let { WakeSettings(it.addresses.mapNotNull(MacAddress::parse), it.manual) } ?: WakeSettings())
        },
        rememberedPasswords = servers.filter { it.encryptedPassword != null }.map { it.id }.toSet(),
    )
}
