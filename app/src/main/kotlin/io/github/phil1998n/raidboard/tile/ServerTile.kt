// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.tile

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.MainActivity
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.RaidboardApplication
import io.github.phil1998n.raidboard.background.BackgroundAccess
import io.github.phil1998n.raidboard.background.HomeNetwork
import io.github.phil1998n.raidboard.background.HttpConsent
import io.github.phil1998n.raidboard.background.meansOffline
import io.github.phil1998n.raidboard.background.newSalt
import io.github.phil1998n.raidboard.data.store.Part
import io.github.phil1998n.raidboard.domain.ArrayState
import io.github.phil1998n.raidboard.domain.DiskHealth
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.StorageStatus
import io.github.phil1998n.raidboard.inAppLanguage
import io.github.phil1998n.raidboard.ui.components.Heat
import io.github.phil1998n.raidboard.ui.components.heat
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.roundToInt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch

/** Was die Kachel zeigt. */
data class TileContent(val title: String, val text: String, val good: Boolean)

/**
 * Stand des gewählten Servers. Bei App-Sperre oder gesperrtem Handy bleibt die Kachel leer und fragt nichts ab.
 * Das Aufziehen der Schnelleinstellungen ist kein Auftrag, den Schlüssel offen durchs Netz zu schicken. Über http fragt
 * die Kachel deshalb nur, wo [consents] es schon für das Widget oder die Benachrichtigungen erlauben.
 */
class ServerTileContent(
    private val context: Context, private val container: AppContainer, private val access: BackgroundAccess,
    private val consents: suspend (Server) -> List<HttpConsent>,
) {
    fun load(phoneLocked: Boolean): Flow<TileContent> = flow {
        val texts = context.inAppLanguage()
        fun neutral(text: Int) = TileContent(texts.getString(R.string.app_name), texts.getString(text), false)
        container.store.load()
        val app = container.store.data.filterNotNull().first()
        if (phoneLocked || app.lockEnabled) return@flow emit(neutral(if (app.lockEnabled) R.string.tile_locked else R.string.tile_check))
        val server = app.activeServer ?: return@flow emit(neutral(R.string.tile_no_server))
        container.lastSeen.load()
        val last = container.lastSeen.section(server.id, Part.STORAGE)
        val old = last.data?.let { storage ->
            val at = last.updatedAt?.takeIf { Duration.between(it, Instant.now()) > FRESH }
            val state = storageText(storage, texts)
            // Ältere Werte immer mit Uhrzeit, sonst sähen sie aktuell aus.
            TileContent(server.name, listOfNotNull(state.first, at?.let(::timeText)).joinToString(", "), state.second && at == null)
        }
        emit(old ?: TileContent(server.name, texts.getString(R.string.tile_loading), false))
        val consent = consents(server).firstOrNull { access.network.fingerprint(it.salt) == it.network }
        val answer = access.ask(server, consent?.salt ?: newSalt(), { false }, consent != null, consent?.network) { it.storage() }
            ?: return@flow if (old == null) emit(TileContent(server.name, texts.getString(R.string.tile_check), false)) else Unit
        emit(
            answer.result.fold(
                { storage -> storageText(storage, texts).let { (text, good) -> TileContent(server.name, text, good) } },
                { TileContent(server.name, texts.getString(if (it.meansOffline()) R.string.tile_offline else R.string.tile_check), false) },
            ),
        )
    }

    private fun timeText(at: Instant): String {
        val local = at.atZone(ZoneId.systemDefault())
        val today = local.toLocalDate() == Instant.now().atZone(ZoneId.systemDefault()).toLocalDate()
        val format = if (today) DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT) else DateTimeFormatter.ofLocalizedDate(FormatStyle.SHORT)
        return local.format(format.withLocale(context.inAppLanguage().resources.configuration.locales[0]))
    }

    internal companion object {
        private val FRESH = Duration.ofMinutes(2)

        /** Das Wichtigste zuerst. */
        fun storageText(storage: StorageStatus, texts: Context): Pair<String, Boolean> {
            val troubled = storage.allDisks.count { it.health == DiskHealth.ERROR || it.health == DiskHealth.WARNING || it.heat == Heat.HOT || (it.errors ?: 0) > 0 }
            val total = storage.totalBytes
            val free = storage.freeBytes
            return when {
                storage.state == ArrayState.STOPPED -> texts.getString(R.string.tile_stopped) to false
                storage.state == ArrayState.PROBLEM -> texts.getString(R.string.array_problem, storage.rawState) to false
                troubled > 0 -> texts.resources.getQuantityString(R.plurals.tile_problems, troubled, troubled) to false
                total == null || free == null || total <= 0 -> texts.getString(R.string.array_running) to true
                else -> texts.getString(R.string.tile_ok, "${(100.0 * (total - free) / total).roundToInt()} %") to true
            }
        }
    }
}

class ServerTile : TileService() {
    private var loading: Job? = null

    override fun onStartListening() {
        val app = applicationContext as RaidboardApplication
        val access = BackgroundAccess(HomeNetwork(getSystemService(ConnectivityManager::class.java)), app.container.networkGeneration)
        val content = ServerTileContent(this, app.container, access) { server -> listOfNotNull(app.widgets.httpConsent(server), app.watcher.httpConsent(server)) }
        loading?.cancel()
        loading = CoroutineScope(Dispatchers.Main).launch { content.load(isLocked && isSecure).collect(::show) }
    }

    override fun onStopListening() {
        loading?.cancel()
    }

    private fun show(content: TileContent) {
        val tile = qsTile ?: return
        tile.state = if (content.good) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.label = content.title
            tile.subtitle = content.text
        } else tile.label = "${content.title}: ${content.text}"
        tile.contentDescription = "${content.title}, ${content.text}"
        tile.updateTile()
    }

    override fun onClick() = if (isLocked) unlockAndRun(::openApp) else openApp()

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun openApp() {
        val intent = Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) startActivityAndCollapse(PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE))
        else @Suppress("DEPRECATION") startActivityAndCollapse(intent)
    }
}
