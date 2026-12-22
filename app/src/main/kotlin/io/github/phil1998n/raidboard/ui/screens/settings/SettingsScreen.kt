package io.github.phil1998n.raidboard.ui.screens.settings

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.store.AppData
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.ui.components.ConfirmDialog
import io.github.phil1998n.raidboard.ui.components.InfoCard

class SettingsActions(
    val onLock: (Boolean) -> Unit,
    val onViewOnly: (Boolean) -> Unit,
    val onAddRemote: (Server) -> Unit,
    val onRemoveRemote: (Server) -> Unit,
    val onRemove: (Server) -> Unit,
)

@Composable
fun SettingsScreen(
    data: AppData,
    lockAvailable: Boolean,
    version: String,
    actions: SettingsActions,
    modifier: Modifier = Modifier,
) {
    var removing by remember { mutableStateOf<Server?>(null) }
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            SwitchRow(
                R.string.setting_lock,
                if (lockAvailable) R.string.setting_lock_text else R.string.setting_lock_unavailable,
                data.lockEnabled, lockAvailable || data.lockEnabled, actions.onLock,
            )
        }
        item {
            SwitchRow(R.string.setting_view_only, R.string.setting_view_only_text, data.viewOnly, true, actions.onViewOnly)
        }
        items(data.servers, key = { it.id }) { server ->
            InfoCard(server.name) {
                server.addresses.forEach { Text(it.url) }
                if (server.remote == null) {
                    TextButton({ actions.onAddRemote(server) }) { Text(stringResource(R.string.add_remote)) }
                } else {
                    TextButton({ actions.onRemoveRemote(server) }) { Text(stringResource(R.string.remove_remote)) }
                }
                TextButton({ removing = server }) { Text(stringResource(R.string.remove_server)) }
            }
        }
        item {
            InfoCard(stringResource(R.string.about)) {
                Text(stringResource(R.string.version, version))
                Text(stringResource(R.string.license))
                Text(stringResource(R.string.disclaimer), style = MaterialTheme.typography.bodySmall)
            }
        }
    }
    removing?.let { server ->
        ConfirmDialog(
            stringResource(R.string.remove_server_title, server.name),
            stringResource(R.string.remove_server_text),
            onConfirm = { removing = null; actions.onRemove(server) },
            onDismiss = { removing = null },
        )
    }
}

@Composable
private fun SwitchRow(title: Int, text: Int, checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(title), style = MaterialTheme.typography.titleMedium)
            Text(stringResource(text), style = MaterialTheme.typography.bodySmall)
        }
        Switch(checked, onChange, enabled = enabled)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ServerSheet(
    data: AppData,
    onSelect: (String) -> Unit,
    onAdd: () -> Unit,
    onSettings: () -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(onDismiss) {
        val activeId = data.activeServer?.id
        data.servers.forEach { ServerRow(it.name, it.local.url, it.id == activeId) { onSelect(it.id) } }
        ServerRow(stringResource(R.string.demo_server), null, activeId == Server.DEMO_ID) { onSelect(Server.DEMO_ID) }
        TextButton(onAdd) { Text(stringResource(R.string.welcome_add)) }
        TextButton(onSettings) { Text(stringResource(R.string.settings)) }
        Spacer(Modifier.height(24.dp))
    }
}

@Composable
private fun ServerRow(name: String, address: String?, selected: Boolean, onClick: () -> Unit) {
    ListItem(
        headlineContent = { Text(name) },
        supportingContent = address?.let { { Text(it) } },
        leadingContent = { RadioButton(selected, onClick = null) },
        modifier = Modifier.clickable(onClick = onClick),
    )
}
