// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.vms

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.domain.ServerAction.VmAction.Kind
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.Access
import io.github.phil1998n.raidboard.ui.state.VmsUiState
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid

@Composable
fun VmsScreen(
    state: VmsUiState,
    onAction: (ServerAction) -> Unit,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    modifier: Modifier = Modifier,
) {
    val all = state.vms.data
    ScreenList(modifier, gap = 14.dp) {
        block("header") {
            ScreenHeader(
                stringResource(R.string.nav_vms),
                when {
                    all != null -> stringResource(R.string.containers_running, all.count { it.state == VmState.RUNNING }, all.size)
                    state.vms.failure != null -> stringResource(R.string.no_connection)
                    else -> stringResource(R.string.loading)
                },
                updatingSince = state.vms.updatingSince,
            )
        }
        if (all == null || state.vms.failure != null) block("section") { SectionContent(state.vms, onRetry, onCheckCertificate) {} }
        if (all != null && all.isEmpty()) block("empty") { MessageCard(R.drawable.ic_desktop, null, stringResource(R.string.no_vms)) }
        all.orEmpty().forEach { vm -> block(vm.id) { VmCard(vm, state.access, onAction) } }
        block("hint") { AccessHint(state.access, Area.VMS) }
    }
}

@Composable
private fun VmCard(vm: VirtualMachine, access: Access, onAction: (ServerAction) -> Unit) = RaidCard(Modifier.fillMaxWidth(), gap = 22.dp, shape = RoundedCornerShape(32.dp)) {
    var choosing by remember { mutableStateOf(false) }
    val on = vm.state == VmState.RUNNING || vm.state == VmState.PAUSED
    val canControl = access.canControl(Area.VMS)
    val enabled = access.isEnabled(ServerAction.VmAction(vm.id, vm.name, Kind.START).target)
    val more = moreActions(vm, onAction)
    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
        BrandLogo(systemBrand(vm.name), vm.name, on, size = 60.dp, shape = CircleShape)
        if (canControl && more.isNotEmpty()) RoundButton(
            R.drawable.ic_dots_three, stringResource(R.string.more_actions, vm.name), { choosing = true }, container = Raid.colors.soft, size = 48.dp, enabled = enabled,
        )
    }
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
            Text(vm.name, style = MaterialTheme.typography.headlineSmall)
            val (text, color) = when (vm.state) {
                VmState.RUNNING -> R.string.state_running to Raid.colors.good
                VmState.PAUSED -> R.string.state_paused to Raid.colors.warning
                VmState.STOPPED -> R.string.vm_off to Raid.colors.muted
                VmState.CRASHED -> R.string.state_crashed to Raid.colors.bad
                VmState.UNKNOWN -> R.string.unknown to Raid.colors.muted
            }
            Text(stringResource(text), color = color, style = MaterialTheme.typography.labelMedium)
        }
        if (canControl) PowerButton(vm, enabled, onAction)
    }
    if (choosing) ActionSheet(vm.name, more, { choosing = false })
}

@Composable
private fun PowerButton(vm: VirtualMachine, enabled: Boolean, onAction: (ServerAction) -> Unit) {
    val (kind, label) = when (vm.state) {
        VmState.RUNNING -> Kind.STOP to R.string.vm_shut_down
        VmState.PAUSED -> Kind.RESUME to R.string.vm_resume
        VmState.STOPPED, VmState.CRASHED -> Kind.START to R.string.vm_start
        VmState.UNKNOWN -> return
    }
    val on = kind == Kind.STOP
    RoundButton(
        if (on) R.drawable.ic_power else R.drawable.ic_play, stringResource(label, vm.name), { onAction(ServerAction.VmAction(vm.id, vm.name, kind)) },
        container = if (on) Orange else Raid.colors.action, content = if (on) Ink else Raid.colors.onAction, size = 60.dp, iconSize = 26.dp, enabled = enabled,
    )
}

@Composable
private fun moreActions(vm: VirtualMachine, onAction: (ServerAction) -> Unit): List<SheetAction> {
    @Composable
    fun action(icon: Int, text: Int, kind: Kind, danger: Boolean = false) =
        SheetAction(icon, stringResource(text), danger) { onAction(ServerAction.VmAction(vm.id, vm.name, kind)) }
    return when (vm.state) {
        VmState.RUNNING -> listOf(
            action(R.drawable.ic_arrow_clockwise, R.string.restart, Kind.REBOOT),
            action(R.drawable.ic_pause, R.string.pause, Kind.PAUSE),
            action(R.drawable.ic_lightning, R.string.force_stop, Kind.FORCE_STOP, danger = true),
        )
        VmState.PAUSED -> listOf(action(R.drawable.ic_lightning, R.string.force_stop, Kind.FORCE_STOP, danger = true))
        else -> emptyList()
    }
}
