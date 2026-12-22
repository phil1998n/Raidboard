package io.github.phil1998n.raidboard.ui.screens.docker

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Area
import io.github.phil1998n.raidboard.domain.Container
import io.github.phil1998n.raidboard.domain.ContainerState
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAction.ContainerAction.Kind
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.Access
import io.github.phil1998n.raidboard.ui.state.ContainerUiState
import io.github.phil1998n.raidboard.ui.state.DockerUiState

@Composable
private fun stateText(state: ContainerState) = stringResource(
    when (state) {
        ContainerState.RUNNING -> R.string.state_running
        ContainerState.PAUSED -> R.string.state_paused
        ContainerState.STOPPED -> R.string.state_stopped
        ContainerState.UNKNOWN -> R.string.unknown
    },
)

@Composable
fun DockerScreen(
    state: DockerUiState,
    onOpen: (String) -> Unit,
    onAction: (ServerAction) -> Unit,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    modifier: Modifier = Modifier,
) {
    var query by rememberSaveable { mutableStateOf("") }
    val all = state.containers.data.orEmpty()
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            SectionContent(state.containers, onRetry, onCheckCertificate) {
                OutlinedTextField(
                    query, { query = it }, Modifier.fillMaxWidth(),
                    label = { Text(stringResource(R.string.search_containers)) }, singleLine = true,
                )
                if (it.isEmpty()) EmptyNote()
            }
        }
        if (state.access.canControl(Area.DOCKER) && all.any { it.updateAvailable == true }) item {
            OutlinedButton(
                { onAction(ServerAction.UpdateAllContainers) },
                enabled = !state.access.isRunning(ServerAction.UpdateAllContainers.target),
            ) { Text(stringResource(R.string.update_all)) }
        }
        items(all.filter { it.name.contains(query.trim(), ignoreCase = true) }, key = { it.id }) { container ->
            InfoCard(container.name, Modifier.clickable { onOpen(container.id) }) {
                Text(listOf(stateText(container.state), container.statusText).joinToString(" · "))
                if (container.updateAvailable == true) Text(stringResource(R.string.update_available))
            }
        }
        item { AccessHint(state.access, Area.DOCKER) }
    }
}

@Composable
fun ContainerScreen(
    state: ContainerUiState,
    onAction: (ServerAction) -> Unit,
    onOpenWebUi: (String) -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            SectionContent(state.containers, onRetry) {
                val container = state.container
                if (container == null) {
                    EmptyNote(stringResource(R.string.container_gone))
                } else {
                    InfoCard(null) {
                        Text(listOf(stateText(container.state), container.statusText).joinToString(" · "))
                        LabeledValue(stringResource(R.string.image), container.image)
                        LabeledValue(
                            stringResource(R.string.autostart),
                            stringResource(if (container.autoStart) R.string.yes else R.string.no),
                        )
                        if (container.ports.isNotEmpty()) {
                            LabeledValue(stringResource(R.string.ports), container.ports.joinToString("\n"))
                        }
                        ContainerActions(container, state.access, onAction, onOpenWebUi)
                        AccessHint(state.access, Area.DOCKER)
                    }
                }
            }
        }
        item {
            InfoCard(stringResource(R.string.logs)) {
                SectionContent(state.logs, onRetry) { lines ->
                    if (lines.isEmpty()) EmptyNote()
                }
            }
        }
        items(state.logs.data.orEmpty().asReversed()) { line ->
            Text(line.message, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ContainerActions(
    container: Container,
    access: Access,
    onAction: (ServerAction) -> Unit,
    onOpenWebUi: (String) -> Unit,
) {
    val actions = if (!access.canControl(Area.DOCKER)) emptyList() else buildList {
        when (container.state) {
            ContainerState.RUNNING -> {
                add(R.string.stop to Kind.STOP)
                add(R.string.restart to Kind.RESTART)
                add(R.string.pause to Kind.PAUSE)
            }
            ContainerState.PAUSED -> {
                add(R.string.resume to Kind.RESUME)
                add(R.string.stop to Kind.STOP)
            }
            ContainerState.STOPPED -> add(R.string.start to Kind.START)
            ContainerState.UNKNOWN -> Unit
        }
        if (container.updateAvailable == true) add(R.string.update to Kind.UPDATE)
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        actions.forEach { (label, kind) ->
            val action = ServerAction.ContainerAction(container.id, container.name, kind)
            OutlinedButton({ onAction(action) }, enabled = !access.isRunning(action.target)) { Text(stringResource(label)) }
        }
        if (container.webUiUrl != null && container.state == ContainerState.RUNNING) {
            OutlinedButton({ onOpenWebUi(container.webUiUrl) }) { Text(stringResource(R.string.open_webui)) }
        }
    }
}
