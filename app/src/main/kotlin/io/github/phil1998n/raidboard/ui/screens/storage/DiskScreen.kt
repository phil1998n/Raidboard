// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.storage

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Area
import io.github.phil1998n.raidboard.domain.Disk
import io.github.phil1998n.raidboard.domain.DiskHealth
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.StorageStatus
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.StorageUiState
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid

@Composable
fun DiskScreen(
    state: StorageUiState,
    diskId: String,
    onBack: () -> Unit,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    onAction: (ServerAction) -> Unit,
    onSmart: (Disk) -> Unit,
    onSetUpAccess: () -> Unit,
    modifier: Modifier = Modifier,
) = HeroPage(
    onBack, modifier, darkStatusIcons = true,
    hero = { Image(painterResource(R.drawable.hero_drive), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) },
) {
    SectionContent(state.storage, onRetry, onCheckCertificate) { storage ->
        val disk = storage.allDisks.firstOrNull { it.id == diskId }
        if (disk == null) MessageCard(R.drawable.ic_hard_drive, null, stringResource(R.string.disk_gone)) else DiskDetails(disk) {
            DriveButtons(disk, storage, state, { if (state.rootReady) onAction(it) else onSetUpAccess() }, onSmart)
        }
    }
}

@Composable
private fun DiskDetails(disk: Disk, buttons: @Composable () -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
            Text(diskLabel(disk.name), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineLarge)
            Text(
                listOfNotNull(bytesText(disk.sizeBytes), disk.device, disk.fileSystem).joinToString(", "),
                color = Raid.colors.muted, style = MaterialTheme.typography.bodyLarge,
            )
        }
        TemperaturePill(disk)
    }
    TemperatureScale(disk)
    disk.fill?.let { fill ->
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            val used = stringResource(R.string.used_of, bytesText(disk.usedBytes), bytesText(disk.sizeBytes))
            Text(stringResource(R.string.space_free, bytesText(disk.freeBytes)), style = MaterialTheme.typography.titleLarge)
            Bar(fill, used, height = 34.dp)
            Muted(used)
        }
    }
    Row(Modifier.height(IntrinsicSize.Min), Arrangement.spacedBy(10.dp)) {
        val errors = disk.errors
        Fact(
            stringResource(R.string.read_errors),
            when (errors) {
                null -> stringResource(R.string.unknown)
                0L -> stringResource(R.string.none)
                else -> errors.toString()
            },
            Modifier.weight(1f).fillMaxHeight(), if ((errors ?: 0) > 0) Raid.colors.bad else Raid.colors.text,
        )
        Fact(
            stringResource(R.string.health),
            stringResource(
                when (disk.health) {
                    DiskHealth.OK -> R.string.disk_ok
                    DiskHealth.WARNING -> R.string.disk_warning
                    DiskHealth.ERROR -> R.string.disk_error
                    DiskHealth.EMPTY, DiskHealth.UNKNOWN -> R.string.unknown
                },
            ),
            Modifier.weight(1f).fillMaxHeight(),
            when (disk.health) {
                DiskHealth.WARNING -> Raid.colors.warning
                DiskHealth.ERROR -> Raid.colors.bad
                else -> Raid.colors.text
            },
        )
    }
    disk.comment?.takeIf(String::isNotBlank)?.let { Muted(it) }
    buttons()
}

@Composable
private fun DriveButtons(disk: Disk, storage: StorageStatus, state: StorageUiState, onAction: (ServerAction) -> Unit, onSmart: (Disk) -> Unit) {
    val canControl = state.access.canControl(Area.DRIVES)
    if (disk.device == null || !canControl && !state.hasKeptSmart(disk)) return
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        // SSDs schlafen nicht. Meldet der Server den Zustand nicht, gibt es auch nichts umzuschalten.
        if (canControl && disk.rotational != false && disk.spinning != null && storage.canSpin) {
            val action = ServerAction.SpinDisk(disk.name, up = !disk.spinning)
            val busy = state.access.isRunning(action.target) || state.access.isRunning(ServerAction.SpinAllDisks(up = true).target)
            SoftButton(
                stringResource(if (busy) R.string.action_running else if (disk.spinning) R.string.disk_sleep else R.string.disk_wake), { onAction(action) },
                Modifier.fillMaxWidth(), if (disk.spinning) R.drawable.ic_moon else R.drawable.ic_sun, enabled = state.access.isReady, busy = busy,
            )
        }
        SoftButton(stringResource(R.string.smart_values), { onSmart(disk) }, Modifier.fillMaxWidth(), R.drawable.ic_shield_check)
    }
}

@Composable
private fun TemperaturePill(disk: Disk) {
    val asleep = disk.spinning == false
    val celsius = disk.temperatureCelsius
    if (!asleep && celsius == null) return
    val (container, content) = when (disk.heat.takeUnless { asleep }) {
        Heat.WARM -> Orange to Ink
        Heat.HOT -> CriticalRed to Color.White
        else -> Raid.colors.soft to Raid.colors.text
    }
    Row(
        Modifier.heightIn(min = 44.dp).clip(RoundedCornerShape(22.dp)).background(container).padding(start = 12.dp, end = 16.dp),
        Arrangement.spacedBy(5.dp), Alignment.CenterVertically,
    ) {
        RaidIcon(if (asleep) R.drawable.ic_moon else R.drawable.ic_thermometer, tint = content, size = 20.dp)
        Text(if (asleep) stringResource(R.string.asleep) else "$celsius °C", color = content, style = MaterialTheme.typography.titleMedium)
    }
}

private val CriticalRed = Color(0xFFD61F1F)
private const val SCALE_START = 20

/** Skala mit den Grenzwerten, die auf dem Server eingestellt sind. Ohne Grenzwerte gibt es keine Skala. */
@Composable
private fun TemperatureScale(disk: Disk) {
    if (disk.spinning == false) return Muted(stringResource(R.string.asleep_text))
    val celsius = disk.temperatureCelsius ?: return
    val warn = disk.warnTemperatureCelsius ?: return
    val critical = disk.criticalTemperatureCelsius?.takeIf { it > warn } ?: return
    if (warn <= SCALE_START) return
    val end = maxOf(critical + 8, celsius + 2)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        val description = stringResource(R.string.temperature_scale, celsius)
        BoxWithConstraints(Modifier.fillMaxWidth().height(34.dp).semantics { contentDescription = description }) {
            Row(Modifier.fillMaxSize().clip(RoundedCornerShape(17.dp)).clearAndSetSemantics {}, Arrangement.spacedBy(3.dp)) {
                Box(Modifier.weight((warn - SCALE_START).toFloat()).fillMaxHeight().background(Raid.colors.track))
                Box(Modifier.weight((critical - warn).toFloat()).fillMaxHeight().background(Orange))
                Box(Modifier.weight((end - critical).toFloat()).fillMaxHeight().background(CriticalRed))
            }
            val position = ((celsius - SCALE_START).toFloat() / (end - SCALE_START)).coerceIn(0f, 1f)
            Box(
                Modifier.offset(x = (maxWidth - 14.dp) * position, y = 1.dp).size(14.dp, 32.dp)
                    .background(Color.White, RoundedCornerShape(7.dp)).padding(3.dp).background(Ink, RoundedCornerShape(4.dp)),
            )
        }
        Muted(
            when (disk.heat) {
                Heat.HOT -> stringResource(R.string.temperature_hot, critical)
                Heat.WARM -> stringResource(R.string.temperature_warm, warn, critical)
                else -> stringResource(R.string.temperature_ok, warn, critical)
            },
        )
    }
}
