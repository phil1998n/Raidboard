package io.github.phil1998n.raidboard.ui.screens.storage

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.Access
import io.github.phil1998n.raidboard.ui.state.StorageUiState

@Composable
fun arrayStateText(storage: StorageStatus): String = when (storage.state) {
    ArrayState.STARTED -> stringResource(R.string.array_started)
    ArrayState.STOPPED -> stringResource(R.string.array_stopped)
    ArrayState.PROBLEM -> stringResource(R.string.array_problem, storage.rawState)
}

@Composable
fun parityText(parity: ParityStatus): String {
    val progress = percentText(parity.progressPercent?.toDouble())
    val date = dateTimeText(parity.lastRun)
    return when (parity.phase) {
        ParityStatus.Phase.NEVER_RUN -> stringResource(R.string.parity_never)
        ParityStatus.Phase.RUNNING -> stringResource(R.string.parity_running, progress)
        ParityStatus.Phase.PAUSED -> stringResource(R.string.parity_paused, progress)
        ParityStatus.Phase.COMPLETED -> stringResource(R.string.parity_completed, date)
        ParityStatus.Phase.CANCELLED -> stringResource(R.string.parity_cancelled, date)
        ParityStatus.Phase.FAILED -> stringResource(R.string.parity_failed, date)
        ParityStatus.Phase.UNKNOWN -> stringResource(R.string.unknown)
    }
}

/** Kurzform einer Platte: Zustand, Temperatur oder Schlaf, Fehler. */
@Composable
fun diskLine(disk: Disk): String = listOfNotNull(
    when (disk.health) {
        DiskHealth.OK -> null
        DiskHealth.WARNING -> stringResource(R.string.disk_warning)
        DiskHealth.ERROR -> stringResource(R.string.disk_error)
        DiskHealth.EMPTY, DiskHealth.UNKNOWN -> stringResource(R.string.unknown)
    },
    when {
        disk.spinning == false -> stringResource(R.string.disk_sleeping)
        disk.temperatureCelsius != null -> "${disk.temperatureCelsius} °C"
        else -> null
    },
    disk.errors?.takeIf { it > 0 }?.let { stringResource(R.string.disk_errors, it) },
).joinToString(" · ").ifEmpty { stringResource(R.string.disk_ok) }

@Composable
fun StorageScreen(
    state: StorageUiState,
    onAction: (ServerAction) -> Unit,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            InfoCard(stringResource(R.string.array)) {
                SectionContent(state.storage, onRetry, onCheckCertificate) { storage ->
                    Text(arrayStateText(storage))
                    Text(stringResource(R.string.used_of, bytesText(storage.usedBytes), bytesText(storage.totalBytes)))
                    if (storage.parities.isNotEmpty()) {
                        Text(parityText(storage.parity))
                        storage.parity.errors?.takeIf { it > 0 }?.let { Text(stringResource(R.string.parity_errors, it)) }
                    }
                    ArrayActions(storage, state.access, onAction)
                    AccessHint(state.access, Area.ARRAY)
                }
            }
        }
        state.storage.data?.let { storage ->
            diskGroup(R.string.parity, storage.parities)
            diskGroup(R.string.disks, storage.disks)
            diskGroup(R.string.pools, storage.pools)
        }
        item {
            InfoCard(stringResource(R.string.shares)) {
                SectionContent(state.shares, onRetry) { shares ->
                    if (shares.isEmpty()) EmptyNote()
                    shares.forEach { LabeledValue(it.name, stringResource(R.string.free_space, bytesText(it.freeBytes))) }
                }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.diskGroup(title: Int, disks: List<Disk>) {
    if (disks.isEmpty()) return
    item {
        InfoCard(stringResource(title)) {
            disks.forEach { disk ->
                LabeledValue(disk.name, diskLine(disk))
                val used = disk.usedBytes
                val size = disk.sizeBytes
                if (used != null && size != null && size > 0) {
                    LinearProgressIndicator({ (used.toFloat() / size).coerceIn(0f, 1f) }, Modifier.fillMaxWidth())
                    Text(stringResource(R.string.used_of, bytesText(used), bytesText(size)))
                } else {
                    Text(bytesText(size))
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ArrayActions(storage: StorageStatus, access: Access, onAction: (ServerAction) -> Unit) {
    if (!access.canControl(Area.ARRAY)) return
    val enabled = !access.isRunning(ServerAction.StopArray.target)
    val actions = buildList {
        when (storage.state) {
            ArrayState.STARTED -> {
                when {
                    storage.parities.isEmpty() -> Unit
                    storage.parity.phase == ParityStatus.Phase.RUNNING -> {
                        add(R.string.pause to ServerAction.PauseParityCheck)
                        add(R.string.cancel to ServerAction.CancelParityCheck)
                    }
                    storage.parity.phase == ParityStatus.Phase.PAUSED -> {
                        add(R.string.resume to ServerAction.ResumeParityCheck)
                        add(R.string.cancel to ServerAction.CancelParityCheck)
                    }
                    else -> {
                        add(R.string.parity_start to ServerAction.StartParityCheck(correct = false))
                        add(R.string.parity_start_correct to ServerAction.StartParityCheck(correct = true))
                    }
                }
                add(R.string.array_stop to ServerAction.StopArray)
            }
            ArrayState.STOPPED -> add(R.string.array_start to ServerAction.StartArray)
            // Bei fehlenden oder falschen Platten entscheidet man das am Server, nicht am Telefon.
            ArrayState.PROBLEM -> Unit
        }
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        actions.forEach { (label, action) ->
            OutlinedButton({ onAction(action) }, enabled = enabled) { Text(stringResource(label)) }
        }
    }
}
