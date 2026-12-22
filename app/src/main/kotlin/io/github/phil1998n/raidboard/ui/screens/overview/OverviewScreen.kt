package io.github.phil1998n.raidboard.ui.screens.overview

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.ContainerState
import io.github.phil1998n.raidboard.domain.VmState
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.storage.arrayStateText
import io.github.phil1998n.raidboard.ui.screens.storage.diskLine
import io.github.phil1998n.raidboard.ui.screens.storage.parityText
import io.github.phil1998n.raidboard.ui.state.OverviewUiState

@Composable
fun OverviewScreen(
    state: OverviewUiState,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            InfoCard(stringResource(R.string.system)) {
                SectionContent(state.system, onRetry, onCheckCertificate) { system ->
                    system.cpuModel?.let { Text(it) }
                    Text(
                        stringResource(
                            R.string.version_uptime,
                            system.unraidVersion ?: stringResource(R.string.unknown),
                            dateTimeText(system.bootedAt),
                        ),
                    )
                    LabeledValue(stringResource(R.string.cpu), percentText(system.cpuPercent))
                    system.cpuPercent?.let { Meter(it / 100) }
                    LabeledValue(stringResource(R.string.memory), percentText(system.memoryPercent))
                    system.memoryPercent?.let { Meter(it / 100) }
                }
                state.temperatures.data?.takeIf { !state.temperatures.isStale }?.forEach {
                    LabeledValue(it.name, String.format(currentLocale(), "%.0f °C", it.celsius))
                }
            }
        }
        item {
            InfoCard(stringResource(R.string.array)) {
                SectionContent(state.storage, onRetry) { storage ->
                    Text(arrayStateText(storage))
                    Text(stringResource(R.string.used_of, bytesText(storage.usedBytes), bytesText(storage.totalBytes)))
                    val used = storage.usedBytes
                    val total = storage.totalBytes
                    if (used != null && total != null && total > 0) Meter(used.toDouble() / total)
                    Text(parityText(storage.parity))
                    storage.allDisks.forEach { LabeledValue(it.name, diskLine(it)) }
                }
            }
        }
        item {
            InfoCard(stringResource(R.string.nav_docker)) {
                SectionContent(state.containers, onRetry) { all ->
                    Text(stringResource(R.string.containers_running, all.count { it.state == ContainerState.RUNNING }, all.size))
                }
            }
        }
        item {
            InfoCard(stringResource(R.string.nav_vms)) {
                SectionContent(state.vms, onRetry) { all ->
                    Text(stringResource(R.string.containers_running, all.count { it.state == VmState.RUNNING }, all.size))
                }
            }
        }
    }
}

@Composable
private fun Meter(fraction: Double) {
    LinearProgressIndicator({ fraction.toFloat().coerceIn(0f, 1f) }, Modifier.fillMaxWidth())
}
