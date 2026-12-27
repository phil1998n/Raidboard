// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.settings

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.watch.WatchData
import io.github.phil1998n.raidboard.watch.WatchProblem
import io.github.phil1998n.raidboard.watch.WatchedServer
import java.time.Instant

class WatchActions(
    val onEnabled: (Server, Boolean) -> Unit,
    val onHttp: (Server, Boolean) -> Unit,
    val onOpenSettings: () -> Unit,
    val onTest: () -> Unit,
    /** `null` ohne echten Server. */
    val onUnraidSettings: (() -> Unit)?,
    /** Mit dem Raidboard-Plugin auf dem Server kommen Meldungen sofort. */
    val onPlugin: (() -> Unit)? = null,
    val onBack: () -> Unit,
)

/** Benachrichtigungen aufs Handy, je Server freiwillig. */
@Composable
fun WatchScreen(servers: List<Server>, data: WatchData, allowed: Boolean, actions: WatchActions) = ScreenList {
    block("header") { SubpageHeader(stringResource(R.string.watch), actions.onBack) }
    block("intro") { Muted(stringResource(R.string.watch_intro)) }
    val blocked = !allowed && data.servers.isNotEmpty()
    if (blocked) block("blocked") { MessageCard(R.drawable.ic_warning, null, stringResource(R.string.watch_blocked)) }
    if (blocked) block("allow") {
        SoftButton(stringResource(R.string.watch_open_settings), actions.onOpenSettings, Modifier.fillMaxWidth(), R.drawable.ic_gear_six)
    }
    if (servers.isEmpty()) block("empty") { MessageCard(R.drawable.ic_hard_drives, null, stringResource(R.string.watch_no_server)) }
    servers.forEach { server ->
        block(server.id) {
            val watched = data.servers[server.id]
            RaidCard(gap = 20.dp) {
                SwitchRow(server.name, watchText(watched), watched != null, true, { actions.onEnabled(server, it) })
                if (watched != null && server.addresses.any { !it.isEncrypted }) {
                    SwitchRow(stringResource(R.string.watch_http), stringResource(R.string.watch_http_text), watched.httpInBackground, true, { actions.onHttp(server, it) })
                }
            }
        }
    }
    block("test") {
        SoftButton(stringResource(R.string.watch_test), actions.onTest, Modifier.fillMaxWidth(), R.drawable.ic_bell)
    }
    if (actions.onPlugin != null) block("plugin") {
        RaidCard {
            Text(stringResource(R.string.watch_faster), style = MaterialTheme.typography.titleMedium)
            Muted(stringResource(R.string.watch_faster_plugin))
            SoftButton(stringResource(R.string.push), actions.onPlugin, Modifier.fillMaxWidth(), R.drawable.ic_puzzle_piece)
        }
    } else if (actions.onUnraidSettings != null) block("faster") {
        RaidCard {
            Text(stringResource(R.string.watch_faster), style = MaterialTheme.typography.titleMedium)
            Muted(stringResource(R.string.watch_faster_text))
            SoftButton(stringResource(R.string.watch_faster_open), actions.onUnraidSettings, Modifier.fillMaxWidth(), R.drawable.ic_sliders_horizontal)
        }
    }
}

@Composable
private fun watchText(watched: WatchedServer?): String {
    if (watched == null) return stringResource(R.string.watch_off)
    val time = recentText(Instant.ofEpochMilli(watched.checkedAt ?: return stringResource(R.string.watch_waiting)))
    return stringResource(
        when (watched.problem) {
            null -> R.string.watch_checked
            WatchProblem.OFFLINE -> R.string.watch_offline
            WatchProblem.CHECK_APP -> R.string.watch_problem
        },
        time,
    )
}
