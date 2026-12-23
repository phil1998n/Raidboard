// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.push

import io.github.phil1998n.raidboard.background.JsonFile
import io.github.phil1998n.raidboard.data.store.SecretCipher
import io.github.phil1998n.raidboard.domain.PushLevel
import io.github.phil1998n.raidboard.domain.ServerNotification
import java.io.File
import java.security.MessageDigest
import java.util.Base64
import kotlin.math.abs
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** Verbindung dieses Handys mit einem Server für Sofortmeldungen. Texte von Meldungen stehen hier nie. */
@Serializable
data class PushEntry(
    /** Unter diesem Namen kennt Google die Anmeldung. */
    val token: String,
    /** Unter dieser Kennung führt das Plugin dieses Handy. */
    val device: String,
    /** Öffentlicher Schlüssel des Servers. Google nimmt nur an, was damit unterschrieben ist. */
    val serverKey: String,
    val level: PushLevel,
    /** Adresse bei Google. */
    val endpoint: String,
    /** [PushSecrets], verschlüsselt. */
    val secrets: String,
    /** Der Server kennt [endpoint] und [level]. */
    val registered: Boolean = false,
    /** Kennungen schon gezeigter Nachrichten. */
    val received: List<String> = emptyList(),
    /** Was schon auf dem Handy stand, gleich auf welchem Weg es kam. */
    val shown: List<Shown> = emptyList(),
) {
    /** [mark] ist ein Hash, aus dem sich die Meldung nicht zurückgewinnen lässt. */
    @Serializable
    data class Shown(val mark: String, val time: Long)
}

@Serializable
internal class PushSecrets(val client: String, val publicKey: String, val privateKey: String, val auth: String) {
    constructor(client: String, keys: PushKeys) : this(client, keys.publicKey.encoded(), keys.privateKey.encoded(), keys.auth.encoded())

    val keys get() = PushKeys(publicKey.decoded(), privateKey.decoded(), auth.decoded())

    fun seal(cipher: SecretCipher) = cipher.encrypt(Json.encodeToString(serializer(), this))
}

/** `null`, wenn sich die Schlüssel auf diesem Gerät nicht mehr entschlüsseln lassen. */
internal fun PushEntry.open(cipher: SecretCipher): PushSecrets? =
    runCatching { Json.decodeFromString(PushSecrets.serializer(), cipher.decrypt(secrets)) }.getOrNull()

private fun ByteArray.encoded(): String = Base64.getUrlEncoder().withoutPadding().encodeToString(this)
private fun String.decoded(): ByteArray = Base64.getUrlDecoder().decode(this)

internal fun hash(text: String) = MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }

@Serializable
data class PushData(val servers: Map<String, PushEntry> = emptyMap())

private const val REMEMBERED = 200
/** So weit dürfen die Zeiten derselben Meldung auf beiden Wegen auseinanderliegen. */
private const val SAME_TIME_MILLIS = 5 * 60_000L

/** Dieselbe Meldung, ob sie über Google kam oder bei der regelmäßigen Abfrage. Der Weg über Google kürzt und glättet Texte. */
internal fun markOf(event: String, subject: String): String {
    fun String.plain() = filter { it.isLetterOrDigit() }.take(30).lowercase()
    return hash(event.plain() + "|" + subject.plain()).take(16)
}

internal fun PushEntry.wasShown(mark: String, time: Long) = shown.any { it.mark == mark && abs(it.time - time) <= SAME_TIME_MILLIS }

internal fun PushEntry.remember(mark: String, time: Long, id: String? = null) = copy(
    received = (listOfNotNull(id) + received).distinct().take(REMEMBERED),
    shown = (listOf(PushEntry.Shown(mark, time)) + shown).take(REMEMBERED),
)

internal val ServerNotification.mark get() = markOf(title, subject)

class PushStore(file: File) {
    private val file = JsonFile(file, PushData.serializer()) { it ?: PushData() }

    /** `null` bis zum ersten Lesen. */
    val data: StateFlow<PushData?> = this.file.data

    suspend fun read(): PushData = file.read()

    suspend fun put(serverId: String, entry: PushEntry) = file.update { it.copy(servers = it.servers + (serverId to entry)) }

    suspend fun remove(serverId: String) = file.update { it.copy(servers = it.servers - serverId) }

    /** Ändert den Eintrag nur, solange es noch die Anmeldung [token] ist. */
    suspend fun change(serverId: String, token: String, change: (PushEntry) -> PushEntry) = file.update { data ->
        data.servers[serverId]?.takeIf { it.token == token }?.let { data.copy(servers = data.servers + (serverId to change(it))) } ?: data
    }
}
