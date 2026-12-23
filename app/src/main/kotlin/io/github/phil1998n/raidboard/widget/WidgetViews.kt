// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.text.format.DateFormat
import android.util.SizeF
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import androidx.annotation.ColorRes
import androidx.annotation.DrawableRes
import io.github.phil1998n.raidboard.LanguageStore
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.ArrayState
import io.github.phil1998n.raidboard.domain.TemperatureReading
import io.github.phil1998n.raidboard.ui.components.Heat
import io.github.phil1998n.raidboard.ui.components.formatBytes
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private enum class Tone(@param:DrawableRes val disc: Int, @param:DrawableRes val tile: Int, @param:ColorRes val on: Int) {
    GOOD(R.drawable.widget_disc_good, R.drawable.widget_tile, R.color.widget_ink),
    WARM(R.drawable.widget_disc_warm, R.drawable.widget_tile_warm, R.color.widget_ink),
    HOT(R.drawable.widget_disc_hot, R.drawable.widget_tile_hot, R.color.widget_white),
}

private class Tile(val label: String, val value: String, val tone: Tone = Tone.GOOD)

private const val TILES_PER_ROW = 4
/** Ab hier passt unter die Übersicht eine Reihe Laufwerke, danach je [ROW] eine weitere. */
private const val FIRST_ROW = 220f
private const val ROW = 58f
private const val MAX_ROWS = 4
/** Längere Meldungen passen im kleinen Widget nur mit kleinerer Schrift in zwei Zeilen. */
private const val LONG_HEADLINE = 24

/** Baut alle Größen auf einmal, der Startbildschirm sucht sich die passende aus. Vor Android 12 zählt die gemeldete Größe. */
internal fun widgetViews(context: Context, id: Int, content: WidgetContent, options: Bundle?): RemoteViews {
    val views = WidgetViews(localized(context), id)
    if (content !is WidgetContent.Values) return views.message(content)
    val sizes = mapOf<SizeF, () -> RemoteViews>(
        SizeF(110f, 110f) to { views.small(content, narrow = true, flat = true) },
        SizeF(110f, 155f) to { views.small(content, narrow = true) },
        SizeF(160f, 145f) to { views.small(content) },
    ) + listOf(260f to 2, 325f to 3).flatMap { (width, columns) ->
        (0..MAX_ROWS).map { rows -> SizeF(width, if (rows == 0) 135f else FIRST_ROW + (rows - 1) * ROW) to { views.wide(content, columns, rows) } }
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return RemoteViews(sizes.mapValues { it.value() })
    val width = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH) ?: 0
    val height = options?.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT) ?: 0
    // Hoch- und Querformat melden nur Grenzen. Im Hochformat gilt die kleinste Breite mit der größten Höhe.
    val best = sizes.filterKeys { it.width <= width && it.height <= height }.maxByOrNull { it.key.width * it.key.height }
    return (best?.value ?: sizes.values.first())()
}

/** Vor Android 13 kennt nur die App ihre Sprache, nicht der Kontext der Anwendung. */
private fun localized(context: Context): Context =
    LanguageStore(context).override()?.let(context::createConfigurationContext) ?: context

private class WidgetViews(private val context: Context, private val id: Int) {
    private val locale: Locale = context.resources.configuration.locales[0]

    fun message(content: WidgetContent): RemoteViews = layout(R.layout.widget_small, if (content == WidgetContent.NoServer) open() else setup()).apply {
        val (icon, title, text) = when (content) {
            WidgetContent.Locked -> Triple(R.drawable.ic_lock, R.string.widget_locked, R.string.widget_locked_text)
            WidgetContent.NoServer -> Triple(R.drawable.ic_plus, R.string.widget_no_server, R.string.widget_no_server_text)
            else -> Triple(R.drawable.ic_hard_drives, R.string.widget_removed, R.string.widget_removed_text)
        }
        status(Tone.GOOD, icon)
        setTextViewText(R.id.widget_name, context.getString(R.string.app_name))
        setTextViewText(R.id.widget_status, context.getString(title))
        setTextViewText(R.id.widget_details, context.getString(text))
        setInt(R.id.widget_details, "setMaxLines", 2)
        setViewVisibility(R.id.widget_refresh, View.GONE)
    }

    /** [narrow]: Die Zeit passt nicht neben das Symbol und steht unten. [flat]: Dort ist dann nur noch für sie Platz. */
    fun small(content: WidgetContent.Values, narrow: Boolean = false, flat: Boolean = false): RemoteViews = layout(R.layout.widget_small, open()).apply {
        val snapshot = content.data.snapshot
        val (tone, icon, headline) = headline(content.data)
        status(tone, icon)
        refresh(content)
        setTextViewText(R.id.widget_name, content.name)
        setTextViewText(R.id.widget_status, headline)
        if (headline.length > LONG_HEADLINE) setTextViewTextSize(R.id.widget_status, TypedValue.COMPLEX_UNIT_SP, 15f)
        val lines = listOfNotNull(
            snapshot?.let { shortTemperatures(it, narrow) }?.takeUnless { flat },
            snapshot?.takeIf { narrow }?.let { time(it.at) },
        ).filter { it.isNotEmpty() }
        val details = lines.joinToString("\n")
        if (narrow) setViewVisibility(R.id.widget_time, View.GONE)
        if (flat) setViewVisibility(R.id.widget_name, View.GONE)
        setInt(R.id.widget_status, "setMaxLines", if (flat) 1 else 2)
        setInt(R.id.widget_details, "setMaxLines", if (narrow && !flat) 2 else 1)
        setTextViewText(R.id.widget_details, details)
        setViewVisibility(R.id.widget_details, if (details.isEmpty()) View.GONE else View.VISIBLE)
    }

    fun wide(content: WidgetContent.Values, columns: Int, rows: Int): RemoteViews = layout(R.layout.widget_wide, open()).apply {
        val snapshot = content.data.snapshot
        val (tone, icon, headline) = headline(content.data)
        status(tone, icon)
        refresh(content)
        setTextViewText(R.id.widget_name, content.name)
        setTextViewText(R.id.widget_status, if (content.data.problem != null && snapshot != null) context.getString(R.string.widget_problem_since, headline) else headline)
        val free = snapshot?.freeBytes?.takeIf { snapshot.state != ArrayState.STOPPED }
        setTextViewText(R.id.widget_free_label, context.getString(if (free != null) R.string.widget_free else R.string.array))
        setTextViewText(
            R.id.widget_free,
            when {
                free != null -> formatBytes(free, locale)
                snapshot?.state == ArrayState.STOPPED -> context.getString(R.string.array_stopped)
                else -> "–"
            },
        )
        tiles(R.id.widget_temperatures, snapshot?.let { overviewTiles(it, columns) }.orEmpty(), columns)
        val disks = snapshot?.let { diskTiles(it, rows * TILES_PER_ROW) }.orEmpty()
        setViewVisibility(R.id.widget_disks, if (disks.isEmpty()) View.GONE else View.VISIBLE)
        removeAllViews(R.id.widget_disks)
        disks.chunked(TILES_PER_ROW).forEach { row ->
            addView(R.id.widget_disks, RemoteViews(context.packageName, R.layout.widget_row).apply { tiles(R.id.widget_row, row, TILES_PER_ROW) })
        }
    }

    private fun layout(layout: Int, onClick: PendingIntent) =
        RemoteViews(context.packageName, layout).apply { setOnClickPendingIntent(android.R.id.background, onClick) }

    private fun RemoteViews.status(tone: Tone, @DrawableRes icon: Int) {
        setInt(R.id.widget_status_icon, "setBackgroundResource", tone.disc)
        setImageViewResource(R.id.widget_status_icon, icon)
        setInt(R.id.widget_status_icon, "setColorFilter", context.getColor(tone.on))
    }

    private fun RemoteViews.refresh(content: WidgetContent.Values) {
        val time = content.data.snapshot?.let { time(it.at) }
        setTextViewText(R.id.widget_time, if (content.refreshing) context.getString(R.string.loading) else time.orEmpty())
        setViewVisibility(R.id.widget_time, if (content.refreshing || time != null) View.VISIBLE else View.GONE)
        setContentDescription(
            R.id.widget_refresh,
            if (time != null) context.getString(R.string.widget_refresh, time) else context.getString(R.string.widget_refresh_first),
        )
        val intent = Intent(context, ServerWidget::class.java).setAction(ServerWidget.ACTION_REFRESH).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        setOnClickPendingIntent(R.id.widget_refresh, PendingIntent.getBroadcast(context, id, intent, FLAGS))
    }

    /** Immer mit Wochentag: Läuft auf dem Handy kein Abruf mehr, sähe eine bloße Uhrzeit von gestern aktuell aus. */
    private fun time(at: Long): String {
        val pattern = DateFormat.getBestDateTimePattern(locale, if (DateFormat.is24HourFormat(context)) "EEEHm" else "EEEhm")
        return DateTimeFormatter.ofPattern(pattern, locale).withZone(ZoneId.systemDefault()).format(Instant.ofEpochMilli(at))
    }

    private fun headline(server: WidgetServer): Triple<Tone, Int, String> {
        val snapshot = server.snapshot
        val worst = snapshot?.disks?.filter { it.trouble != null }?.minByOrNull { it.trouble!!.ordinal }
        fun text(id: Int, vararg args: Any) = context.getString(id, *args)
        return when {
            server.problem == WidgetProblem.OFFLINE -> Triple(Tone.WARM, R.drawable.ic_wifi_slash, text(R.string.no_connection))
            server.problem == WidgetProblem.CHECK_APP -> Triple(Tone.WARM, R.drawable.ic_warning, text(R.string.widget_check_app))
            snapshot == null -> Triple(Tone.GOOD, R.drawable.ic_hard_drives, text(R.string.widget_waiting))
            snapshot.state == ArrayState.PROBLEM -> Triple(Tone.HOT, R.drawable.ic_warning, text(R.string.array_problem, snapshot.rawState))
            worst != null -> {
                val message = when (worst.trouble!!) {
                    DiskTrouble.ERROR -> R.string.disk_reports_error
                    DiskTrouble.HOT -> R.string.disk_hot
                    DiskTrouble.READ_ERRORS -> R.string.disk_has_errors
                    DiskTrouble.WARM -> R.string.disk_warm
                    DiskTrouble.WARNING -> R.string.disk_reports_warning
                }
                val icon = if (worst.trouble == DiskTrouble.HOT || worst.trouble == DiskTrouble.WARM) R.drawable.ic_thermometer else R.drawable.ic_warning
                Triple(if (worst.trouble.severe) Tone.HOT else Tone.WARM, icon, text(message, diskLabel(worst.name)))
            }
            snapshot.state == ArrayState.STOPPED -> Triple(Tone.WARM, R.drawable.ic_pause, text(R.string.array_is_stopped))
            snapshot.parityPercent != null -> Triple(Tone.GOOD, R.drawable.ic_shield_check, text(R.string.widget_parity, snapshot.parityPercent))
            else -> Triple(Tone.GOOD, R.drawable.ic_check, text(R.string.all_good))
        }
    }

    private fun degrees(celsius: Int) = context.getString(R.string.widget_degrees, celsius)

    private fun WidgetTemperature.label() = when (kind) {
        TemperatureReading.Kind.CPU -> context.getString(R.string.cpu)
        TemperatureReading.Kind.GPU -> context.getString(R.string.temperature_gpu)
        TemperatureReading.Kind.BOARD -> context.getString(R.string.widget_board)
        else -> name
    }

    private fun diskLabel(name: String) = io.github.phil1998n.raidboard.ui.components.diskLabel(name, context.resources)

    private fun hottest(snapshot: WidgetSnapshot) = snapshot.disks.filter { it.celsius != null }
        .maxWithOrNull(compareBy({ it.heat?.ordinal ?: 0 }, { it.celsius }))

    private fun shortTemperatures(snapshot: WidgetSnapshot, narrow: Boolean) = listOfNotNull(
        snapshot.temperatures.firstOrNull()?.let { context.getString(R.string.widget_temperature, it.label(), it.celsius) },
        hottest(snapshot)?.let { context.getString(R.string.widget_temperature, diskLabel(it.name), it.celsius) },
    ).take(if (narrow) 1 else 2).joinToString(", ")

    private fun overviewTiles(snapshot: WidgetSnapshot, columns: Int): List<Tile> {
        val disk = hottest(snapshot)?.let(::diskTile)
        val sensors = snapshot.temperatures.map {
            val tone = when (it.level) {
                TemperatureReading.Level.CRITICAL -> Tone.HOT
                TemperatureReading.Level.WARNING -> Tone.WARM
                else -> Tone.GOOD
            }
            Tile(it.label(), degrees(it.celsius), tone)
        }
        return sensors.take(if (disk == null) columns else columns - 1) + listOfNotNull(disk)
    }

    private fun diskTile(disk: WidgetDisk) = Tile(
        if (disk.name.equals("parity", ignoreCase = true)) context.getString(R.string.widget_parity_disk) else diskLabel(disk.name),
        when {
            disk.celsius != null -> degrees(disk.celsius)
            disk.sleeping -> context.getString(R.string.widget_sleeping)
            else -> "–"
        },
        when {
            disk.heat == Heat.HOT || disk.trouble == DiskTrouble.ERROR || disk.trouble == DiskTrouble.READ_ERRORS -> Tone.HOT
            disk.heat == Heat.WARM || disk.trouble != null -> Tone.WARM
            else -> Tone.GOOD
        },
    )

    /** Passen nicht alle Laufwerke, stehen die auffälligen vorn. */
    private fun diskTiles(snapshot: WidgetSnapshot, space: Int): List<Tile> {
        val disks = if (snapshot.disks.size <= space) snapshot.disks else snapshot.disks.sortedBy { it.trouble?.ordinal ?: Int.MAX_VALUE }
        return disks.take(space).map(::diskTile)
    }

    private fun RemoteViews.tiles(parent: Int, tiles: List<Tile>, columns: Int) {
        removeAllViews(parent)
        if (tiles.isEmpty()) return
        repeat(columns) { index ->
            val tile = tiles.getOrNull(index)
            addView(
                parent,
                RemoteViews(context.packageName, R.layout.widget_tile).apply {
                    // Leere Plätze halten die Spalten gleich breit.
                    if (tile == null) return@apply setViewVisibility(R.id.widget_tile, View.INVISIBLE)
                    setInt(R.id.widget_tile, "setBackgroundResource", tile.tone.tile)
                    setTextViewText(R.id.widget_tile_label, tile.label)
                    setTextViewText(R.id.widget_tile_value, tile.value)
                    if (tile.tone != Tone.GOOD) listOf(R.id.widget_tile_label, R.id.widget_tile_value).forEach { setTextColor(it, context.getColor(tile.tone.on)) }
                },
            )
        }
    }

    private fun open() = activity(WidgetOpenActivity::class.java)

    private fun setup() = activity(WidgetSetupActivity::class.java)

    private fun activity(target: Class<*>): PendingIntent = PendingIntent.getActivity(
        context, id,
        Intent(context, target).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), FLAGS,
    )

    private companion object {
        const val FLAGS = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    }
}
