// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.push

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.RaidboardApplication
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.store.AppData
import io.github.phil1998n.raidboard.data.store.SecretCipher
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.watch.WatchNotifier
import java.security.SecureRandom
import java.time.Instant
import java.util.Base64
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChangedBy
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Eine Nachricht des Plugins. Sie wird nur angezeigt und löst nie etwas aus. */
internal class PushMessage(val id: String, val time: Instant, val level: PushLevel, val event: String, val subject: String, val text: String, val more: String, val isTest: Boolean) {
    val mark get() = markOf(event, subject, text)
    val full get() = hash(listOf(event, subject, text, more).joinToString("\u0000")).take(16)
}

private const val MAX_TEXT = 1000

internal fun parsePushMessage(plain: ByteArray): PushMessage? {
    val root = runCatching { Json.parseToJsonElement(plain.decodeToString()) as? JsonObject }.getOrNull() ?: return null
    fun text(name: String) = (root[name] as? JsonPrimitive)?.takeIf { it.isString }?.content?.take(MAX_TEXT).orEmpty()
    if ((root["v"] as? JsonPrimitive)?.content != "1") return null
    val time = (root["time"] as? JsonPrimitive)?.content?.toLongOrNull()?.takeIf { it in 1..32_503_680_000 } ?: return null
    return PushMessage(
        text("id").ifEmpty { return null }.take(100), Instant.ofEpochSecond(time), PushLevel.entries.firstOrNull { it.key == text("level") } ?: PushLevel.WARNINGS,
        text("event"), text("subject"), text("text"), text("more"),
        (root["test"] as? JsonPrimitive)?.content == "true",
    )
}

/**
 * Sofortmeldungen: Der Server verschlüsselt sie für dieses Handy und übergibt sie Google zur Zustellung. Google sieht
 * nur, wann etwas kommt und wie groß es ungefähr ist. Ohne Zutun ist das für jeden Server aus.
 */
class Push(
    private val context: Context,
    private val container: AppContainer,
    private val store: PushStore,
    private val cipher: SecretCipher,
    private val provider: PushProvider = GooglePush(context),
    private val notifier: WatchNotifier = WatchNotifier(context),
) {
    /** Immer nur ein An- oder Abmelden, damit sich zwei nicht überholen. */
    private val changing = Mutex()
    private val receiving = Mutex()

    /** `null` bis zum ersten Lesen. */
    val data: StateFlow<PushData?> = store.data

    fun launch(work: suspend Push.() -> Unit) = container.scope.launch { attempt { work() } }

    /** Räumt nach entfernten Servern auf. */
    fun watch() = launch {
        store.read()
        setReceiving()
        container.store.data.filterNotNull().distinctUntilChangedBy { data -> data.servers.map { it.id } }.collect { app ->
            attempt { (store.read().servers.keys - app.servers.map { it.id }.toSet()).forEach { forget(it) } }
        }
    }

    private suspend fun app(): AppData {
        container.store.load()
        return container.store.data.filterNotNull().first()
    }

    /** Verbindet dieses Handy mit dem Server oder erneuert die Verbindung. Braucht die Anmeldung als root. */
    suspend fun connect(connection: ServerConnection, level: PushLevel) = changing.withLock {
        val id = connection.server.id
        val serverKey = connection.web.plugin(PluginCommand.Key).key ?: throw ApiFailure.NotApplied()
        val old = store.read().servers[id]
        // Nach einem anderen Schlüssel des Servers, etwa nach einer Neuinstallation, zählt die alte Anmeldung bei Google nicht mehr.
        val usable = old?.takeIf { it.serverKey == serverKey }
        val secrets = usable?.open(cipher) ?: PushSecrets(random(), PushKeys.create())
        val token = usable?.token ?: random()
        if (old != null && usable == null) attempt { provider.unregister(old.token, old.serverKey) }
        // Schon vor der Anmeldung, falls Google nur Apps nimmt, die auch empfangen können.
        setReceiving(true)
        val endpoint = try {
            provider.register(token, serverKey)
        } catch (e: ApiFailure) {
            setReceiving()
            throw e
        }
        // Erst merken, dann beim Server anmelden: So ist schon die erste Nachricht zu entschlüsseln.
        store.put(
            id,
            PushEntry(
                token, deviceOf(secrets.client), serverKey, level, endpoint, secrets.seal(cipher), registered = false,
                received = old?.received.orEmpty(), shown = old?.shown.orEmpty(), waiting = usable?.waiting.orEmpty(),
            ),
        )
        try {
            connection.web.plugin(
                PluginCommand.Register(secrets.client, Build.MODEL.orEmpty().take(40), level, PushSubscription(endpoint, secrets.publicKey, secrets.auth)),
            )
        } catch (e: ApiFailure) {
            // Blieb nur die Antwort aus, kennt der Server das Handy vielleicht schon. Dann steht der Eintrag als unfertig da.
            if (usable == null && e !is ApiFailure.OutcomeUnknown) forget(id)
            throw e
        }
        store.change(id, token) { it.copy(registered = true) }
        // Vielleicht hat gerade erst jemand Benachrichtigungen erlaubt.
        showWaiting()
    }

    /** Wirkt sofort und auch ohne Verbindung zum Server. Der vergisst das Handy gleich mit, wenn das ohne neue Anmeldung geht. */
    suspend fun disconnect(connection: ServerConnection) = changing.withLock {
        val id = connection.server.id
        val client = store.read().servers[id]?.open(cipher)?.client
        forget(id)
        if (client != null && !connection.server.isDemo) attempt { connection.web.plugin(PluginCommand.Unregister(client)) }
    }

    private suspend fun forget(serverId: String) {
        // Nicht während gerade eine Nachricht ankommt, sonst erschiene sie erst nach dem Aufräumen.
        val entry = receiving.withLock {
            store.read().servers[serverId]?.also {
                store.remove(serverId)
                notifier.cancelPush(serverId)
            }
        } ?: return
        setReceiving()
        attempt { provider.unregister(entry.token, entry.serverKey) }
    }

    /** Liefert, was der Zustelldienst dem Server geantwortet hat. */
    suspend fun test(connection: ServerConnection): PluginAnswer {
        val client = store.read().servers[connection.server.id]?.open(cipher)?.client ?: throw ApiFailure.NotApplied()
        return connection.web.plugin(PluginCommand.Test(client))
    }

    /** Teilt dem Server eine neue Adresse mit, wenn das ohne Nachfrage geht. */
    suspend fun finish(connection: ServerConnection) {
        val entry = store.read().servers[connection.server.id] ?: return
        if (!entry.registered) attempt { connect(connection, entry.level) }
    }

    /** Google hat dem Handy eine neue Adresse gegeben. Bis der Server sie kennt, kommt nichts mehr an. */
    internal suspend fun moved(token: String, endpoint: String) = receiving.withLock {
        val (id, entry) = entryOf(token) ?: return@withLock
        if (entry.endpoint == endpoint) return@withLock
        store.change(id, token) { it.copy(endpoint = endpoint, registered = false) }
        val app = app()
        app.servers.firstOrNull { it.id == id }?.let { notifier.renewPush(it, app.lockEnabled) } ?: Unit
    }

    internal suspend fun received(token: String, encrypted: ByteArray) = receiving.withLock {
        val (id, entry) = entryOf(token) ?: return@withLock
        val message = entry.read(encrypted) ?: return@withLock
        if (notifier.allowed) return@withLock show(id, message)
        // Nicht gezeigt heißt nicht erledigt. Sie wartet verschlüsselt, bis Android Benachrichtigungen wieder zulässt.
        if (message.isTest || message.id in entry.received || entry.waitingMessages().any { it.id == message.id }) return@withLock
        store.change(id, token) { it.copy(waiting = (it.waiting + Base64.getEncoder().encodeToString(encrypted)).takeLast(MOST_WAITING)) }
    }

    /** Zeigt nach, was ankam, als Android keine Benachrichtigungen zuließ. */
    suspend fun showWaiting() = receiving.withLock {
        if (!notifier.allowed) return@withLock
        store.read().servers.filterValues { it.waiting.isNotEmpty() }.forEach { (id, entry) ->
            entry.waitingMessages().forEach { show(id, it) }
            store.change(id, entry.token) { it.copy(waiting = it.waiting - entry.waiting.toSet()) }
        }
    }

    private fun PushEntry.read(encrypted: ByteArray): PushMessage? = open(cipher)?.keys?.let { decryptPush(encrypted, it) }?.let(::parsePushMessage)

    private fun PushEntry.waitingMessages() = waiting.mapNotNull { read(Base64.getDecoder().decode(it)) }

    private suspend fun show(id: String, message: PushMessage) {
        val entry = store.read().servers[id] ?: return
        val app = app()
        val server = app.servers.firstOrNull { it.id == id } ?: return
        val time = message.time.toEpochMilli()
        if (message.id in entry.received || !message.isTest && entry.wasShown(message.mark, message.full, time)) return
        notifier.show(server, message, app.lockEnabled)
        store.change(id, entry.token) { it.remember(message.mark, time, message.id, message.full) }
    }

    private suspend fun entryOf(token: String) = store.read().servers.entries.firstOrNull { it.value.token == token }?.toPair()

    /** Was über Google schon da war, zeigt die regelmäßige Prüfung nicht noch einmal, und umgekehrt. */
    suspend fun unseen(serverId: String, items: List<ServerNotification>): List<ServerNotification> {
        val entry = store.read().servers[serverId] ?: return items
        return items.filterNot { item -> item.timestamp?.let { entry.cameByPush(item.mark, it.toEpochMilli()) } == true }
    }

    suspend fun remember(serverId: String, items: List<ServerNotification>) {
        val entry = store.read().servers[serverId] ?: return
        store.change(serverId, entry.token) { items.fold(it) { all, item -> all.remember(item.mark, item.timestamp?.toEpochMilli() ?: return@fold all) } }
    }

    /** Solange niemand Sofortmeldungen nutzt, ist der Empfänger ganz abgeschaltet. */
    private suspend fun setReceiving(on: Boolean? = null) {
        val state = if (on ?: store.read().servers.isNotEmpty()) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        val receiver = ComponentName(context, PushReceiver::class.java)
        if (context.packageManager.getComponentEnabledSetting(receiver) != state) {
            context.packageManager.setComponentEnabledSetting(receiver, state, PackageManager.DONT_KILL_APP)
        }
    }

    internal suspend fun acknowledge(received: Bundle) = (provider as? GooglePush)?.acknowledge(received)

    companion object {
        /** So viele Nachrichten warten je Server höchstens, die neuesten zählen. */
        private const val MOST_WAITING = 20

        fun deviceOf(client: String) = hash("raidboard-device:$client").take(16)

        private fun random(): String = Base64.getUrlEncoder().withoutPadding().encodeToString(ByteArray(24).also(SecureRandom()::nextBytes))
    }
}

/** Nimmt Nachrichten der Play-Dienste an. Das Recht im Manifest lässt nur sie durch, gelten tut aber nur, was sich entschlüsseln lässt. */
class PushReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val extras = runCatching { intent.extras }.getOrNull() ?: return
        val push = (context.applicationContext as RaidboardApplication).push
        val pending = goAsync()
        push.launch {
            try {
                withTimeoutOrNull(LONGEST) {
                    when (intent.action) {
                        "com.google.android.c2dm.intent.RECEIVE" -> {
                            val token = extras.getString("subtype")?.takeIf { it.startsWith(GooglePush.SUBTYPE) }?.removePrefix(GooglePush.SUBTYPE)
                            val message = extras.getByteArray("rawData")
                            if (token != null && message != null) attempt { received(token, message) }
                        }
                        "com.google.android.c2dm.intent.REGISTRATION" ->
                            extras.getString(GooglePush.REGISTRATION)?.let(GooglePush::movedTo)?.let { (token, endpoint) -> attempt { moved(token, endpoint) } }
                    }
                    acknowledge(extras)
                }
            } finally {
                pending.finish()
            }
        }
    }

    private companion object {
        /** Danach hielte Android die App für abgestürzt. */
        val LONGEST = 9.seconds
    }
}
