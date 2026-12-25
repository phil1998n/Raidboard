// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.storage

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.Access
import io.github.phil1998n.raidboard.ui.state.StorageUiState
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import kotlin.math.roundToInt

@Composable
fun arrayStateText(storage: StorageStatus): String = when (storage.state) {
    ArrayState.STARTED -> stringResource(R.string.array_running)
    ArrayState.STOPPED -> stringResource(R.string.array_is_stopped)
    ArrayState.PROBLEM -> stringResource(R.string.array_problem, storage.rawState)
}

@Composable
internal fun parityText(parity: ParityStatus): String {
    val date = dateText(parity.lastRun)
    return when (parity.phase) {
        ParityStatus.Phase.NEVER_RUN -> stringResource(R.string.parity_never)
        ParityStatus.Phase.RUNNING -> parity.speedMbPerSecond?.let { stringResource(R.string.parity_speed, it) } ?: stringResource(R.string.state_running)
        ParityStatus.Phase.PAUSED -> stringResource(R.string.parity_is_paused)
        ParityStatus.Phase.COMPLETED -> stringResource(R.string.parity_completed, date)
        ParityStatus.Phase.CANCELLED -> stringResource(R.string.parity_cancelled, date)
        ParityStatus.Phase.FAILED -> stringResource(R.string.parity_failed, date)
        ParityStatus.Phase.UNKNOWN -> stringResource(R.string.unknown)
    }
}

@Composable
fun StorageScreen(
    state: StorageUiState,
    onAction: (ServerAction) -> Unit,
    onDisk: (Disk) -> Unit,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    onShare: (Share) -> Unit,
    onParityHistory: () -> Unit,
    onSetUpAccess: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var managing by remember { mutableStateOf(false) }
    val storage = state.storage.data
    val onDrives = { action: ServerAction -> if (state.rootReady) onAction(action) else onSetUpAccess() }
    val actions = storage?.let { arrayActions(it, state.access, onAction, onDrives) }.orEmpty()
    ScreenList(modifier) {
        block("header") {
            ScreenHeader(
                stringResource(R.string.nav_storage),
                when {
                    storage != null -> arrayStateText(storage) + ", " + storage.allDisks.size.let { pluralStringResource(R.plurals.drives, it, it) }
                    state.storage.failure != null -> stringResource(R.string.no_connection)
                    else -> stringResource(R.string.loading)
                },
                updatingSince = state.storage.updatingSince,
            ) {
                if (actions.isNotEmpty()) RoundButton(
                    R.drawable.ic_dots_three, stringResource(R.string.manage_array), { managing = true },
                    enabled = state.access.isEnabled(ServerAction.StopArray.target),
                )
            }
        }
        block("tabs") {
            Tabs(listOf(stringResource(R.string.array), stringResource(R.string.pools), stringResource(R.string.shares)), tab, { tab = it })
        }
        val shown = state.forecasts.filter { it.isArray == (tab == 0) }
        if (tab < 2 && shown.isNotEmpty()) block("forecast") { ForecastCard(shown) }
        when (tab) {
            0 -> arrayTab(state, onAction, onDisk, onParityHistory, onRetry, onCheckCertificate)
            1 -> block("pools") {
                SectionContent(state.storage, onRetry, onCheckCertificate, showUpdating = false) { data ->
                    if (data.pools.isEmpty()) MessageCard(R.drawable.ic_database, null, stringResource(R.string.no_pools))
                    data.pools.forEach { PoolCard(it, onDisk) }
                    if (data.pools.isNotEmpty() && data.state == ArrayState.STARTED && state.access.canControl(Area.DRIVES)) MoverCard(state, data.parity.isActive, onDrives)
                }
            }
            else -> block("shares") {
                SectionContent(state.shares, onRetry, onCheckCertificate) { shares ->
                    if (shares.isEmpty()) MessageCard(R.drawable.ic_folder, null, stringResource(R.string.no_shares))
                    else SharesCard(shares, onShare.takeUnless { state.access.viewOnly })
                }
            }
        }
    }
    if (managing && state.access.isReady) ActionSheet(stringResource(R.string.manage_array), actions, { managing = false })
}

private fun LazyListScope.arrayTab(
    state: StorageUiState,
    onAction: (ServerAction) -> Unit,
    onDisk: (Disk) -> Unit,
    onParityHistory: () -> Unit,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
) {
    block("array") {
        SectionContent(state.storage, onRetry, onCheckCertificate, showUpdating = false) { storage ->
            ArrayCard(storage, onDisk)
            if (storage.state == ArrayState.STOPPED && state.access.canControl(Area.ARRAY)) PillButton(
                stringResource(R.string.array_start), { onAction(ServerAction.StartArray()) }, icon = R.drawable.ic_play,
                colors = Pills.orange, enabled = state.access.isReady, busy = state.access.isRunning(ServerAction.StopArray.target),
            )
            if (storage.parities.isNotEmpty()) {
                ParityCard(storage.parity) {
                    if (storage.parity.isActive && state.access.canControl(Area.ARRAY)) ParityButtons(storage.parity, state.access, onAction)
                    storage.parities.forEach { DiskRow(it, onDisk) }
                    SoftButton(stringResource(R.string.parity_history), onParityHistory, Modifier.fillMaxWidth(), R.drawable.ic_archive)
                }
            }
            AccessHint(state.access, Area.ARRAY)
        }
    }
}

@Composable
private fun ArrayCard(storage: StorageStatus, onDisk: (Disk) -> Unit) = RaidCard(gap = 20.dp) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.Bottom) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.still_free), color = Raid.colors.muted, style = MaterialTheme.typography.labelMedium)
            Text(bytesText(storage.freeBytes), style = MaterialTheme.typography.displayMedium)
        }
        storage.totalBytes?.let {
            Text(stringResource(R.string.of_total, bytesText(it)), Modifier.padding(bottom = 6.dp), color = Raid.colors.muted, style = MaterialTheme.typography.bodyLarge)
        }
    }
    if (storage.disks.isNotEmpty()) {
        var chosen by rememberSaveable { mutableStateOf<String?>(null) }
        val selected = storage.disks.firstOrNull { it.id == chosen } ?: storage.disks.maxBy { it.urgency }
        Capsules(storage.disks, selected) { chosen = it.id }
        SelectedDisk(selected) { onDisk(selected) }
    }
}

/** Ohne eigene Wahl steht die Platte vorn, die am ehesten Aufmerksamkeit braucht. */
private val Disk.urgency: Int
    get() = when {
        health == DiskHealth.ERROR || heat == Heat.HOT -> 3
        (errors ?: 0) > 0 -> 2
        health == DiskHealth.WARNING || heat == Heat.WARM -> 1
        else -> 0
    }

@Composable
private fun Capsules(disks: List<Disk>, selected: Disk, onSelect: (Disk) -> Unit) = BoxWithConstraints {
    val gap = 10.dp
    // Bis zu fünf Platten füllen die Breite, mehr lassen sich waagerecht schieben.
    val fitting = if (disks.size <= 5) minOf(84.dp, (maxWidth - gap * (disks.size - 1)) / disks.size) else minOf(84.dp, (maxWidth - gap * 5) / 5.5f)
    // Große Schrift braucht breitere Säulen.
    val width = maxOf(fitting, 50.dp * LocalDensity.current.fontScale)
    Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(gap)) {
        disks.forEach { disk ->
            val active = disk.id == selected.id
            val label = diskLabel(disk.name)
            val fill = disk.fill
            val description = stringResource(R.string.disk_capsule, label, percentText(fill?.times(100)?.toDouble()))
            Column(
                Modifier.width(width)
                    .selectable(active, role = Role.Tab) { onSelect(disk) }
                    .semantics { contentDescription = description },
                Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally,
            ) {
                val asleep = disk.spinning == false
                Box(
                    Modifier.fillMaxWidth()
                        .border(2.dp, if (active) Raid.colors.text else Color.Transparent, RoundedCornerShape(24.dp))
                        .padding(4.dp).height(168.dp).clip(RoundedCornerShape(20.dp)).background(Raid.colors.soft),
                    Alignment.BottomCenter,
                ) {
                    val color = when {
                        active -> Orange
                        asleep -> Raid.colors.muted
                        else -> Raid.colors.text
                    }
                    val onColor = if (active) Ink else Raid.colors.card
                    if (fill != null) Box(
                        Modifier.fillMaxWidth().fillMaxHeight(fill.coerceAtLeast(.24f)).background(color, RoundedCornerShape(20.dp)).padding(top = 12.dp),
                        Alignment.TopCenter,
                    ) {
                        if (asleep) RaidIcon(R.drawable.ic_moon, tint = onColor, size = 20.dp)
                        else Text(
                            percentText(fill * 100.0), Modifier.clearAndSetSemantics {}, color = onColor, maxLines = 1,
                            style = MaterialTheme.typography.labelSmall, softWrap = false,
                        )
                    }
                }
                Text(
                    label, Modifier.clearAndSetSemantics {}, color = if (active) Raid.colors.text else Raid.colors.muted, maxLines = 1,
                    overflow = TextOverflow.Ellipsis, style = if (active) MaterialTheme.typography.labelSmall else MaterialTheme.typography.bodySmall,
                )
            }
        }
    }
}

/** Name und Zustand in einer Zeile, etwa „Disk 3, 47 °C, 3 Lesefehler“. */
@Composable
private fun diskLine(disk: Disk, withName: Boolean): String = listOfNotNull(
    diskLabel(disk.name).takeIf { withName },
    when {
        disk.spinning == false -> stringResource(R.string.disk_sleeping)
        disk.temperatureCelsius != null -> "${disk.temperatureCelsius} °C"
        else -> null
    },
    disk.errors?.takeIf { it > 0 }?.coerceAtMost(Int.MAX_VALUE.toLong())?.toInt()?.let { pluralStringResource(R.plurals.read_error_count, it, it) },
    stringResource(R.string.disk_error).takeIf { disk.health == DiskHealth.ERROR },
).joinToString(", ")

@Composable
private fun Disk.lineColor(): Color = when {
    urgency >= 2 -> Raid.colors.bad
    urgency == 1 -> Raid.colors.warning
    else -> Raid.colors.muted
}

@Composable
private fun SelectedDisk(disk: Disk, onClick: () -> Unit) = Row(
    Modifier.fillMaxWidth().clip(RoundedCornerShape(32.dp)).background(Raid.colors.soft).clickable(role = Role.Button, onClick = onClick)
        .padding(start = 22.dp, top = 7.dp, end = 7.dp, bottom = 7.dp),
    Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
) {
    Column(Modifier.weight(1f)) {
        Text(stringResource(R.string.used_of, bytesText(disk.usedBytes), bytesText(disk.sizeBytes)), style = MaterialTheme.typography.titleSmall)
        Text(diskLine(disk, withName = true), color = disk.lineColor(), style = MaterialTheme.typography.labelSmall)
    }
    IconDisc(R.drawable.ic_arrow_right, container = Raid.colors.action, content = Raid.colors.onAction, size = 50.dp)
}

@Composable
private fun DiskRow(disk: Disk, onDisk: (Disk) -> Unit) = IconRow(
    diskLabel(disk.name), listOf(bytesText(disk.sizeBytes), diskLine(disk, withName = false)).filter(String::isNotEmpty).joinToString(", "),
    Modifier.clip(RoundedCornerShape(24.dp)).clickable { onDisk(disk) }, textColor = disk.lineColor(),
    leading = { IconDisc(R.drawable.ic_hard_drive) },
    trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
)

/** Wann der Platz ausgeht. */
@Composable
fun ForecastCard(forecasts: List<Forecast>, onClick: (() -> Unit)? = null) = RaidCard(Modifier.fillMaxWidth(), onClick = onClick) {
    forecasts.forEach { forecast ->
        val name = if (forecast.isArray) stringResource(R.string.forecast_array) else diskLabel(forecast.name)
        val weeks = (forecast.days / 7).roundToInt()
        val months = (forecast.days / 30.4).roundToInt()
        IconRow(
            when {
                forecast.days < 7 -> stringResource(R.string.forecast_soon, name)
                weeks < 9 -> stringResource(R.string.forecast_text, name, pluralStringResource(R.plurals.forecast_weeks, weeks, weeks))
                else -> stringResource(R.string.forecast_text, name, pluralStringResource(R.plurals.forecast_months, months, months))
            },
            stringResource(R.string.forecast_basis, percentText(forecast.usedPercent)),
            leading = { IconDisc(R.drawable.ic_chart_line, container = Raid.colors.soft, content = if (forecast.days < 30) Raid.colors.bad else Raid.colors.warning) },
        )
    }
}

/** Fortschritt der Paritätsprüfung oder das letzte Ergebnis. */
@Composable
fun ParityCard(
    parity: ParityStatus,
    modifier: Modifier = Modifier,
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit = {},
) = RaidCard(modifier.fillMaxWidth(), onClick = onClick) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
            Text(stringResource(R.string.parity_check), style = MaterialTheme.typography.titleLarge)
            Text(parityText(parity), color = Raid.colors.muted, style = MaterialTheme.typography.bodyMedium)
        }
        if (parity.isActive) Text(percentText(parity.progressPercent?.toDouble()), style = MaterialTheme.typography.headlineMedium)
    }
    if (parity.isActive) Bar((parity.progressPercent ?: 0) / 100f, percentText(parity.progressPercent?.toDouble()), color = Orange)
    parity.errors?.takeIf { it > 0 }?.let {
        Text(pluralStringResource(R.plurals.problems, it, it), color = Raid.colors.bad, style = MaterialTheme.typography.titleSmall)
    }
    content()
}

@Composable
private fun ParityButtons(parity: ParityStatus, access: Access, onAction: (ServerAction) -> Unit) {
    val enabled = access.isEnabled(ServerAction.PauseParityCheck.target)
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp)) {
        if (parity.phase == ParityStatus.Phase.RUNNING) SoftButton(
            stringResource(R.string.pause), { onAction(ServerAction.PauseParityCheck) }, Modifier.weight(1f), R.drawable.ic_pause, enabled = enabled,
        ) else SoftButton(
            stringResource(R.string.resume), { onAction(ServerAction.ResumeParityCheck) }, Modifier.weight(1f), R.drawable.ic_play, enabled = enabled,
        )
        SoftButton(stringResource(R.string.cancel), { onAction(ServerAction.CancelParityCheck) }, Modifier.weight(1f), R.drawable.ic_x, enabled = enabled)
    }
}

@Composable
private fun PoolCard(pool: Disk, onDisk: (Disk) -> Unit) = RaidCard(onClick = { onDisk(pool) }) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(diskLabel(pool.name), style = MaterialTheme.typography.titleLarge)
            Text(diskLine(pool, withName = false), color = pool.lineColor(), style = MaterialTheme.typography.bodyMedium)
        }
        RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp)
    }
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.Bottom) {
        Text(stringResource(R.string.space_free, bytesText(pool.freeBytes)), Modifier.weight(1f), style = MaterialTheme.typography.headlineMedium)
        pool.sizeBytes?.let { Muted(stringResource(R.string.of_total, bytesText(it)), Modifier.padding(bottom = 4.dp)) }
    }
    pool.fill?.let { Bar(it, stringResource(R.string.used_of, bytesText(pool.usedBytes), bytesText(pool.sizeBytes)), height = 34.dp) }
}

/** Unraid sperrt den Mover, solange die Parität arbeitet. */
@Composable
private fun MoverCard(state: StorageUiState, parityActive: Boolean, onDrives: (ServerAction) -> Unit) = RaidCard {
    val running = state.moverRunning.takeUnless { it.isStale }?.data == true
    IconRow(
        stringResource(R.string.mover),
        stringResource(
            when {
                running -> R.string.mover_running
                parityActive -> R.string.mover_parity
                else -> R.string.mover_text
            },
        ),
        leading = { IconDisc(R.drawable.ic_arrow_right) },
    )
    PillButton(
        stringResource(R.string.mover_start), { onDrives(ServerAction.StartMover) }, icon = R.drawable.ic_play,
        enabled = state.access.isReady && !parityActive, busy = running || state.access.isRunning(ServerAction.StartMover.target),
    )
}

@Composable
private fun SharesCard(shares: List<Share>, onShare: ((Share) -> Unit)?) = RaidCard(gap = 18.dp) {
    shares.forEach { share ->
        IconRow(
            share.name, share.comment?.takeIf(String::isNotBlank),
            if (onShare == null) Modifier else Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button) { onShare(share) },
            leading = { IconDisc(R.drawable.ic_folder) },
        ) {
            Text(stringResource(R.string.space_free, bytesText(share.freeBytes)), style = MaterialTheme.typography.titleSmall)
        }
    }
}

/** Unraid schaltet Platten nur bei laufendem Array, und nicht, während die Parität alle braucht. */
internal val StorageStatus.canSpin get() = state == ArrayState.STARTED && !parity.isActive

/** Aktionen, die gerade sinnvoll und erlaubt sind. */
@Composable
private fun arrayActions(
    storage: StorageStatus, access: Access, onAction: (ServerAction) -> Unit, onDrives: (ServerAction) -> Unit,
): List<SheetAction> {
    @Composable
    fun action(icon: Int, text: Int, action: ServerAction, danger: Boolean = false) = SheetAction(icon, stringResource(text), danger) { onAction(action) }
    val drives = if (!storage.canSpin || !access.canControl(Area.DRIVES)) emptyList() else listOf(
        SheetAction(R.drawable.ic_moon, stringResource(R.string.disks_sleep)) { onDrives(ServerAction.SpinAllDisks(up = false)) },
        SheetAction(R.drawable.ic_sun, stringResource(R.string.disks_wake)) { onDrives(ServerAction.SpinAllDisks(up = true)) },
    )
    if (!access.canControl(Area.ARRAY)) return drives
    return drives + when (storage.state) {
        ArrayState.STARTED -> buildList {
            when {
                storage.parities.isEmpty() -> Unit
                storage.parity.isActive -> {
                    if (storage.parity.phase == ParityStatus.Phase.RUNNING) add(action(R.drawable.ic_pause, R.string.parity_pause, ServerAction.PauseParityCheck))
                    else add(action(R.drawable.ic_play, R.string.parity_resume, ServerAction.ResumeParityCheck))
                    add(action(R.drawable.ic_x, R.string.parity_cancel, ServerAction.CancelParityCheck))
                }
                else -> {
                    add(action(R.drawable.ic_shield_check, R.string.parity_start, ServerAction.StartParityCheck(correct = false)))
                    add(action(R.drawable.ic_pencil_simple, R.string.parity_start_correct, ServerAction.StartParityCheck(correct = true)))
                }
            }
            add(action(R.drawable.ic_stop, R.string.array_stop, ServerAction.StopArray, danger = true))
        }
        ArrayState.STOPPED -> listOf(action(R.drawable.ic_play, R.string.array_start, ServerAction.StartArray()))
        // Bei fehlenden oder falschen Platten entscheidet man das am Server, nicht am Telefon.
        ArrayState.PROBLEM -> emptyList()
    }
}
