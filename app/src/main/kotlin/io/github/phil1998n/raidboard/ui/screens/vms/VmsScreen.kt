package io.github.phil1998n.raidboard.ui.screens.vms

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Area
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAction.VmAction.Kind
import io.github.phil1998n.raidboard.domain.VirtualMachine
import io.github.phil1998n.raidboard.domain.VmState
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.Access
import io.github.phil1998n.raidboard.ui.state.VmsUiState

@Composable
fun VmsScreen(
    state: VmsUiState,
    onAction: (ServerAction) -> Unit,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { SectionContent(state.vms, onRetry, onCheckCertificate) { if (it.isEmpty()) EmptyNote() } }
        items(state.vms.data.orEmpty(), key = { it.id }) { vm ->
            InfoCard(vm.name) {
                Text(
                    stringResource(
                        when (vm.state) {
                            VmState.RUNNING -> R.string.state_running
                            VmState.PAUSED -> R.string.state_paused
                            VmState.STOPPED -> R.string.state_stopped
                            VmState.CRASHED -> R.string.state_crashed
                            VmState.UNKNOWN -> R.string.unknown
                        },
                    ),
                )
                VmActions(vm, state.access, onAction)
            }
        }
        item { AccessHint(state.access, Area.VMS) }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun VmActions(vm: VirtualMachine, access: Access, onAction: (ServerAction) -> Unit) {
    if (!access.canControl(Area.VMS)) return
    val actions = when (vm.state) {
        VmState.RUNNING -> listOf(
            R.string.stop to Kind.STOP, R.string.restart to Kind.REBOOT,
            R.string.pause to Kind.PAUSE, R.string.force_stop to Kind.FORCE_STOP,
        )
        VmState.PAUSED -> listOf(R.string.resume to Kind.RESUME, R.string.force_stop to Kind.FORCE_STOP)
        VmState.STOPPED, VmState.CRASHED -> listOf(R.string.start to Kind.START)
        VmState.UNKNOWN -> emptyList()
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        actions.forEach { (label, kind) ->
            val action = ServerAction.VmAction(vm.id, vm.name, kind)
            OutlinedButton({ onAction(action) }, enabled = !access.isRunning(action.target)) { Text(stringResource(label)) }
        }
    }
}
