// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.overview

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.ArrayState
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.StorageStatus
import io.github.phil1998n.raidboard.ui.components.AccessHint
import io.github.phil1998n.raidboard.ui.components.IconDisc
import io.github.phil1998n.raidboard.ui.components.IconRow
import io.github.phil1998n.raidboard.ui.components.Muted
import io.github.phil1998n.raidboard.ui.components.RoundButton
import io.github.phil1998n.raidboard.ui.screens.storage.arrayStateText
import io.github.phil1998n.raidboard.ui.state.Access
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Raid

/** Knopf am Serverbild. Das Menü schwebt darunter, jede Aktion fragt danach noch einmal nach. */
@Composable
fun ServerMenu(
    serverName: String,
    storage: StorageStatus,
    access: Access,
    powerSupported: Boolean,
    onAction: (ServerAction) -> Unit,
    /** Führt zur Einrichtung des Verwaltungszugangs. `null`, solange es sie nicht gibt. */
    onSetUpAccess: (() -> Unit)?,
    modifier: Modifier = Modifier,
) = Box(modifier) {
    var open by remember { mutableStateOf(false) }
    val label = stringResource(R.string.control_server, serverName)
    if (access.isRunning(ServerAction.StopArray.target) || access.isRunning(ServerAction.RestartServer.target)) {
        val busy = stringResource(R.string.action_running)
        Box(
            Modifier.size(56.dp).background(Color.White, CircleShape).semantics { contentDescription = busy }, Alignment.Center,
        ) { CircularProgressIndicator(Modifier.size(24.dp), Ink, 2.5.dp) }
    } else {
        RoundButton(R.drawable.ic_power, label, { open = true }, container = Color.White, content = Ink, size = 56.dp, enabled = access.isReady)
    }
    DropdownMenu(
        open && access.isReady, { open = false }, Modifier.width(272.dp), DpOffset(0.dp, 8.dp),
        shape = RoundedCornerShape(32.dp), containerColor = Raid.colors.card, tonalElevation = 0.dp, shadowElevation = 12.dp,
    ) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp), Arrangement.spacedBy(2.dp)) {
            Column(Modifier.padding(start = 6.dp, end = 6.dp, bottom = 8.dp)) {
                Text(serverName, style = MaterialTheme.typography.titleLarge)
                Muted(arrayStateText(storage))
            }
            val choose = { action: ServerAction -> open = false; onAction(action) }
            if (access.canControl(ServerAction.StopArray.area)) {
                when (storage.state) {
                    ArrayState.STARTED -> MenuItem(R.drawable.ic_stop, R.string.array_stop) { choose(ServerAction.StopArray) }
                    ArrayState.STOPPED -> MenuItem(R.drawable.ic_play, R.string.array_start) { choose(ServerAction.StartArray()) }
                    // Bei fehlenden oder falschen Platten entscheidet man das am Server, nicht am Telefon.
                    ArrayState.PROBLEM -> Muted(stringResource(R.string.array_problem_hint), Modifier.padding(6.dp))
                }
            } else AccessHint(access, ServerAction.StopArray.area, Modifier.padding(vertical = 8.dp))
            if (access.canControl(ServerAction.RestartServer.area)) {
                HorizontalDivider(Modifier.padding(horizontal = 6.dp, vertical = 6.dp), color = Raid.colors.track)
                if (powerSupported) {
                    MenuItem(R.drawable.ic_arrow_clockwise, R.string.restart) { choose(ServerAction.RestartServer) }
                    MenuItem(R.drawable.ic_power, R.string.shut_down, danger = true) { choose(ServerAction.ShutDownServer) }
                } else {
                    Muted(stringResource(R.string.power_unsupported), Modifier.padding(6.dp))
                    if (onSetUpAccess != null) MenuItem(R.drawable.ic_key, R.string.power_set_up) { open = false; onSetUpAccess() }
                }
            }
        }
    }
}

@Composable
private fun MenuItem(icon: Int, text: Int, danger: Boolean = false, onClick: () -> Unit) {
    val color = if (danger) Raid.colors.bad else Raid.colors.text
    IconRow(
        stringResource(text), null,
        Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = onClick).padding(6.dp),
        titleColor = color, leading = { IconDisc(icon, content = color) },
    )
}
