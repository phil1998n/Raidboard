package io.github.phil1998n.raidboard.ui.screens.notifications

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.Area
import io.github.phil1998n.raidboard.domain.Importance
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.NotificationsUiState

@Composable
fun NotificationsScreen(
    state: NotificationsUiState,
    onAction: (ServerAction) -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var showArchive by rememberSaveable { mutableStateOf(false) }
    val section = if (showArchive) state.archive else state.unread
    val canArchive = !showArchive && state.access.canControl(Area.NOTIFICATIONS)
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(!showArchive, { showArchive = false }, { Text(stringResource(R.string.unread)) })
                FilterChip(showArchive, { showArchive = true }, { Text(stringResource(R.string.archive)) })
            }
        }
        item {
            SectionContent(section, onRetry) { list ->
                when {
                    list.isEmpty() -> EmptyNote(stringResource(R.string.no_notifications))
                    canArchive -> OutlinedButton(
                        { onAction(ServerAction.ArchiveAllNotifications) },
                        enabled = !state.access.isRunning(ServerAction.ArchiveAllNotifications.target),
                    ) { Text(stringResource(R.string.archive_all)) }
                }
            }
        }
        items(section.data.orEmpty(), key = { it.id }) { item ->
            InfoCard(item.title) {
                Text(
                    stringResource(
                        when (item.importance) {
                            Importance.ALERT -> R.string.disk_error
                            Importance.WARNING -> R.string.disk_warning
                            Importance.INFO -> R.string.disk_ok
                        },
                    ),
                )
                Text(item.subject)
                if (item.description.isNotBlank()) Text(item.description)
                Text(dateTimeText(item.timestamp), style = MaterialTheme.typography.bodySmall)
                if (canArchive) {
                    val action = ServerAction.ArchiveNotification(item.id)
                    TextButton({ onAction(action) }, enabled = !state.access.isRunning(action.target)) {
                        Text(stringResource(R.string.archive_action))
                    }
                }
            }
        }
        item { AccessHint(state.access, Area.NOTIFICATIONS) }
    }
}
