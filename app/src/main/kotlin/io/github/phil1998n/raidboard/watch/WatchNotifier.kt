// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.watch

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.PersistableBundle
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.net.toUri
import io.github.phil1998n.raidboard.MainActivity
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.RaidboardApplication
import io.github.phil1998n.raidboard.background.CoroutineJobService
import io.github.phil1998n.raidboard.domain.Importance
import io.github.phil1998n.raidboard.domain.PushLevel
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerNotification
import io.github.phil1998n.raidboard.inAppLanguage
import io.github.phil1998n.raidboard.push.PushMessage
import io.github.phil1998n.raidboard.push.hash

private val Context.raidboard get() = applicationContext as RaidboardApplication

/**
 * Zeigt Meldungen an. Bei App-Sperre enthalten sie keine Texte des Servers, ebenso auf einem Sperrbildschirm, der
 * vertrauliche Inhalte ausblendet.
 */
class WatchNotifier(private val context: Context) {
    private val compat = NotificationManagerCompat.from(context)
    private val manager = context.getSystemService(NotificationManager::class.java)

    private enum class Channel(val id: String, val title: Int, val importance: Int) {
        ALERTS("alerts", R.string.watch_channel_alerts, NotificationManagerCompat.IMPORTANCE_HIGH),
        WARNINGS("warnings", R.string.watch_channel_warnings, NotificationManagerCompat.IMPORTANCE_DEFAULT),
        NEWS("news", R.string.push_channel_news, NotificationManagerCompat.IMPORTANCE_LOW),
        REACH("reach", R.string.watch_channel_reach, NotificationManagerCompat.IMPORTANCE_DEFAULT),
    }

    val allowed: Boolean get() = compat.areNotificationsEnabled()

    fun show(server: Server, event: WatchEvent, locked: Boolean) {
        val texts = context.inAppLanguage()
        when (event) {
            is WatchEvent.News -> show(server, event.items, locked, texts)
            WatchEvent.Offline -> post(
                server, STATE, Channel.REACH, locked, texts.getString(R.string.watch_server_offline, server.name), texts.getString(R.string.watch_server_offline_text),
            )
            WatchEvent.Online -> post(server, STATE, Channel.REACH, locked, texts.getString(R.string.watch_server_online, server.name), null)
            WatchEvent.Problem -> post(
                server, STATE, Channel.REACH, locked, texts.getString(R.string.watch_server_problem, server.name), texts.getString(R.string.watch_server_problem_text),
            )
        }
    }

    private fun show(server: Server, items: List<ServerNotification>, locked: Boolean, texts: Context) {
        // Mit Sperre sagen einzelne Meldungen nichts, eine genügt.
        if (items.size > MOST_AT_ONCE || locked) return post(
            server, MANY, channel(items), locked,
            texts.resources.getQuantityString(R.plurals.watch_new, items.size, items.size), texts.getString(R.string.watch_new_text),
        )
        items.forEach { item ->
            post(server, MESSAGE + item.id, channel(listOf(item)), false, item.title, item.subject, item.description, item.timestamp?.toEpochMilli())
        }
    }

    internal fun show(server: Server, message: PushMessage, locked: Boolean) {
        val texts = context.inAppLanguage()
        val channel = when (message.level) {
            PushLevel.ALERTS -> Channel.ALERTS
            PushLevel.WARNINGS -> Channel.WARNINGS
            PushLevel.ALL -> if (message.isTest) Channel.WARNINGS else Channel.NEWS
        }
        // Mit Sperre genügt eine Meldung ohne Inhalt.
        val tag = INSTANT + if (locked) MANY else hash(message.id).take(16)
        if (message.isTest) post(server, tag, channel, locked, texts.getString(R.string.push_test_title), texts.getString(R.string.push_test_text))
        else post(server, tag, channel, locked, message.event.ifBlank { server.name }, message.subject, listOf(message.text, message.more).filter { it.isNotBlank() }.joinToString("\n"), message.time.toEpochMilli())
    }

    fun renewPush(server: Server, locked: Boolean) {
        val texts = context.inAppLanguage()
        post(server, RENEW, Channel.REACH, locked, texts.getString(R.string.push_renew_title), texts.getString(R.string.push_renew_text, server.name))
    }

    private fun channel(items: List<ServerNotification>) = if (items.any { it.importance == Importance.ALERT }) Channel.ALERTS else Channel.WARNINGS

    fun test() {
        val texts = context.inAppLanguage()
        createChannels(texts)
        notify("test", builder(Channel.WARNINGS).setContentTitle(texts.getString(R.string.app_name)).setContentText(texts.getString(R.string.watch_test_text)).build())
    }

    private fun post(
        server: Server, tag: String, channel: Channel, locked: Boolean, title: String, text: String?, more: String = "", at: Long? = null,
    ) {
        val texts = context.inAppLanguage()
        createChannels(texts)
        val open = open(server)
        val neutral = builder(channel).setContentTitle(texts.getString(R.string.app_name)).setContentText(texts.getString(R.string.watch_hidden))
            .setContentIntent(open).build()
        val shown = if (locked) neutral else builder(channel).setContentTitle(title).setContentText(text).setSubText(server.name).setContentIntent(open)
            .setStyle(NotificationCompat.BigTextStyle().bigText(listOf(text.orEmpty(), more).filter { it.isNotBlank() }.joinToString("\n")))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(neutral)
            .apply { if (at != null) setWhen(at).setShowWhen(true) }.build()
        notify("${server.id}/$tag", shown)
    }

    private fun builder(channel: Channel) =
        NotificationCompat.Builder(context, channel.id).setSmallIcon(R.drawable.ic_hard_drives).setColor(ORANGE).setAutoCancel(true)

    // Vor jedem Aufruf im Hintergrund prüft der Watcher `allowed`. Fehlt das Recht trotzdem, zeigt Android einfach nichts.
    @SuppressLint("MissingPermission", "NotificationPermission")
    private fun notify(tag: String, notification: Notification) {
        if (allowed) compat.notify(tag, ID, notification)
    }

    /** Legt die Kanäle an oder passt ihre Namen der Sprache an. Was dort jemand eingestellt hat, bleibt. */
    private fun createChannels(texts: Context) = compat.createNotificationChannelsCompat(
        Channel.entries.map { NotificationChannelCompat.Builder(it.id, it.importance).setName(texts.getString(it.title)).build() },
    )

    private fun open(server: Server): PendingIntent = PendingIntent.getActivity(
        // Die Adresse unterscheidet die Aufträge je Server, gelesen wird sie nirgends.
        context, 0, Intent(context, WatchOpenActivity::class.java).setData("raidboard:${server.id}".toUri()).putExtra(WatchOpenActivity.SERVER, server.id),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /** Nimmt Meldungen zurück, die am Server schon gelesen sind. */
    fun keepOnly(serverId: String, unread: Set<String>) {
        val prefix = "$serverId/$MESSAGE"
        cancelWhere { it.startsWith(prefix) && it.removePrefix(prefix) !in unread || unread.isEmpty() && it == "$serverId/$MANY" }
    }

    fun cancel(serverId: String) = cancelWhere { it.startsWith("$serverId/") }

    /** Nimmt nur zurück, was mit den Sofortmeldungen zusammenhängt. */
    fun cancelPush(serverId: String) = cancelWhere { it.startsWith("$serverId/$INSTANT") || it == "$serverId/$RENEW" }

    fun cancelAll() = compat.cancelAll()

    private fun cancelWhere(matches: (String) -> Boolean) =
        manager.activeNotifications.mapNotNull { it.tag }.filter(matches).forEach { compat.cancel(it, ID) }

    private companion object {
        const val ID = 1
        const val STATE = "state"
        const val MANY = "many"
        const val MESSAGE = "message/"
        const val INSTANT = "instant/"
        const val RENEW = "push"
        const val MOST_AT_ONCE = 5
        const val ORANGE = 0xFFFF8C2F.toInt()
    }
}

class WatchJob : CoroutineJobService(Watcher.CHECK_JOB) {
    override fun start(extras: PersistableBundle, finished: () -> Unit) = raidboard.watcher.launch {
        try {
            run(extras)
        } finally {
            finished()
        }
    }
}

/**
 * Zwischenstation beim Tipp auf eine Benachrichtigung. MainActivity nimmt von außen bewusst keine Angaben an, deshalb
 * hinterlegt diese nicht exportierte Activity den Wunsch in der App. Erfüllt wird er erst hinter der App-Sperre.
 */
class WatchOpenActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        intent.getStringExtra(SERVER)?.let { raidboard.container.openNotifications(it) }
        startActivity(
            Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        finish()
    }

    internal companion object {
        const val SERVER = "server"
    }
}
