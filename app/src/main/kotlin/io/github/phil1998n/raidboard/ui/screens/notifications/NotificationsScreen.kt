// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.notifications

import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Area
import io.github.phil1998n.raidboard.domain.Importance
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerNotification
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.NotificationsUiState
import io.github.phil1998n.raidboard.ui.theme.Danger
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid

@Composable
fun NotificationsScreen(
    state: NotificationsUiState,
    onAction: (ServerAction) -> Unit,
    onBack: () -> Unit,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    modifier: Modifier = Modifier,
    onWatch: (() -> Unit)? = null,
) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val showArchive = tab == 1
    val section = if (showArchive) state.archive else state.unread
    val canArchive = !showArchive && state.access.canControl(Area.NOTIFICATIONS)
    val list = section.data
    ScreenList(modifier, gap = 14.dp) {
        block("header") { SubpageHeader(stringResource(R.string.notifications), onBack) }
        block("tabs") { Tabs(listOf(stringResource(R.string.unread), stringResource(R.string.archive)), tab, { tab = it }) }
        if (list == null || section.failure != null || section.outdated) block("section") { SectionContent(section, onRetry, onCheckCertificate) {} }
        if (list != null && list.isEmpty()) block("empty") {
            if (showArchive) MessageCard(R.drawable.ic_archive, null, stringResource(R.string.nothing_archived))
            else MessageCard(R.drawable.ic_check, stringResource(R.string.all_read), stringResource(R.string.no_notifications), iconColor = Raid.colors.good)
        }
        list.orEmpty().forEach { item ->
            block(item.id) {
                val action = ServerAction.ArchiveNotification(item.id)
                NotificationCard(item, if (canArchive) ({ onAction(action) }) else null, state.access.isEnabled(action.target))
            }
        }
        if (canArchive && list.orEmpty().size > 1) block("all") {
            QuietButton(
                stringResource(R.string.archive_all), { onAction(ServerAction.ArchiveAllNotifications) },
                enabled = state.access.isEnabled(ServerAction.ArchiveAllNotifications.target),
            )
        }
        if (onWatch != null && !showArchive) block("watch") {
            SoftButton(stringResource(R.string.watch), onWatch, Modifier.fillMaxWidth(), R.drawable.ic_bell, container = Raid.colors.card)
        }
        block("hint") { AccessHint(state.access, Area.NOTIFICATIONS) }
    }
}

@Composable
private fun NotificationCard(item: ServerNotification, onArchive: (() -> Unit)?, enabled: Boolean) = RaidCard(Modifier.fillMaxWidth(), padding = 16.dp) {
    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        val description = stringResource(
            when (item.importance) {
                Importance.ALERT -> R.string.importance_alert
                Importance.WARNING -> R.string.disk_warning
                Importance.INFO -> R.string.importance_info
            },
        )
        val described = Modifier.semantics { contentDescription = description }
        when (item.importance) {
            Importance.ALERT -> IconDisc(R.drawable.ic_warning, described, Danger, Color.White)
            Importance.WARNING -> IconDisc(R.drawable.ic_warning, described, Orange, Ink)
            Importance.INFO -> IconDisc(R.drawable.ic_info, described)
        }
        Column(Modifier.weight(1f), Arrangement.spacedBy(3.dp)) {
            Text(item.title, style = MaterialTheme.typography.titleMedium)
            Text(item.subject, style = MaterialTheme.typography.bodyMedium)
            if (item.description.isNotBlank()) Text(item.description, color = Raid.colors.muted, style = MaterialTheme.typography.bodyMedium)
            Muted(dateTimeText(item.timestamp), Modifier.padding(top = 3.dp))
        }
        if (onArchive != null) RoundButton(
            R.drawable.ic_archive, stringResource(R.string.archive_action), onArchive, Modifier.align(Alignment.CenterVertically),
            container = Raid.colors.soft, size = 48.dp, iconSize = 22.dp, enabled = enabled,
        )
    }
}
