// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.plugin

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.Fan
import io.github.phil1998n.raidboard.domain.Gpu
import io.github.phil1998n.raidboard.domain.PluginFeature
import io.github.phil1998n.raidboard.domain.PluginStatus
import io.github.phil1998n.raidboard.domain.Zfs
import io.github.phil1998n.raidboard.domain.ZfsPool
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Danger
import io.github.phil1998n.raidboard.ui.theme.Raid

/** Ob es zu Grafikkarte, Lüftern oder ZFS etwas zu zeigen gibt. */
internal val PluginStatus.hasHardware: Boolean
    get() = isOk(PluginFeature.GPU) && gpus.isNotEmpty() || isOk(PluginFeature.FANS) && fans.isNotEmpty() || healthyPools.isNotEmpty()

private val PluginStatus.pools get() = if (isOk(PluginFeature.ZFS)) zfs?.pools.orEmpty() else emptyList()
private val PluginStatus.healthyPools get() = pools.filter { it.healthy }
internal val PluginStatus.brokenPools get() = pools.filterNot { it.healthy }

@Composable
internal fun HardwareCard(status: PluginStatus) = RaidCard(gap = 22.dp) {
    if (status.isOk(PluginFeature.GPU)) status.gpus.forEach { GpuPart(it) }
    if (status.isOk(PluginFeature.FANS) && status.fans.isNotEmpty()) FanPart(status.fans)
    if (status.healthyPools.isNotEmpty()) status.zfs?.let { ZfsPart(it, status.healthyPools) }
}

@Composable
private fun GpuPart(gpu: Gpu) = Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
    val details = listOfNotNull(
        gpu.temperature?.let { "${it.toInt()} °C" },
        gpu.watts?.let { String.format(currentLocale(), "%.0f W", it) },
        gpu.fanPercent?.let { stringResource(R.string.gpu_fan, percentText(it.toDouble())) } ?: gpu.fanRpm?.let { stringResource(R.string.gpu_fan, rpmText(it)) },
    )
    IconRow(
        gpu.name, if (gpu.asleep) stringResource(R.string.asleep) else details.joinToString(", ").ifEmpty { null },
        leading = { IconDisc(R.drawable.ic_graphics_card) },
    )
    if (gpu.asleep) return@Column
    val used = gpu.memoryUsed
    val total = gpu.memoryTotal
    if (gpu.load != null || used != null) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
        gpu.load?.let { Fact(stringResource(R.string.gpu_load), percentText(it), Modifier.weight(1f)) }
        if (used != null) Fact(
            stringResource(R.string.gpu_memory), if (total != null) stringResource(R.string.used_of, bytesText(used), bytesText(total)) else bytesText(used), Modifier.weight(1f),
        )
    }
}

@Composable
private fun FanPart(fans: List<Fan>) = Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
    IconRow(stringResource(R.string.fans), null, leading = { IconDisc(R.drawable.ic_fan) })
    fans.forEach { fan ->
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
            Text(fan.name, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
            // Gemeldet werden nur Lüfter, die sich schon einmal gedreht haben.
            Text(
                if (fan.rpm == 0) stringResource(R.string.fan_stopped) else rpmText(fan.rpm),
                color = if (fan.rpm == 0) Raid.colors.warning else Raid.colors.text, style = MaterialTheme.typography.titleSmall,
            )
        }
    }
}

@Composable
private fun rpmText(rpm: Int) = stringResource(R.string.fan_rpm, rpm)

@Composable
private fun ZfsPart(zfs: Zfs, pools: List<ZfsPool>) = Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
    val hits = zfs.cacheHitPercent
    IconRow(
        stringResource(R.string.zfs),
        zfs.cacheBytes?.let { size ->
            if (hits != null) stringResource(R.string.zfs_cache_hits, bytesText(size), percentText(hits)) else stringResource(R.string.zfs_cache, bytesText(size))
        },
        leading = { IconDisc(R.drawable.ic_database) },
    )
    pools.forEach { PoolRow(it) }
}

@Composable
private fun PoolRow(pool: ZfsPool) = Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
        Text(pool.name, Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
        Text(if (pool.healthy) stringResource(R.string.disk_ok) else pool.state, style = MaterialTheme.typography.titleSmall)
    }
    val size = pool.size
    val used = pool.used
    if (size != null && used != null && size > 0) {
        val text = stringResource(R.string.used_of, bytesText(used), bytesText(size))
        Bar(used.toFloat() / size, text)
        Muted(text)
    }
    when {
        pool.scanPercent != null -> Muted(stringResource(R.string.zfs_scan_running, percentText(pool.scanPercent)))
        pool.lastScan != null -> {
            val errors = pool.scanErrors?.coerceAtMost(Int.MAX_VALUE.toLong())?.toInt() ?: 0
            val date = dateText(pool.lastScan)
            Muted(
                if (errors == 0) stringResource(R.string.zfs_scan_clean, date) else pluralStringResource(R.plurals.zfs_scan_errors, errors, date, errors),
                color = if (errors == 0) Raid.colors.muted else Raid.colors.bad,
            )
        }
    }
}

/** Steht immer oben auf der Übersicht, auch wenn der übrige Teil ausgeblendet ist. */
@Composable
internal fun BrokenPoolCard(pool: ZfsPool) = RaidCard {
    IconRow(
        stringResource(R.string.zfs_problem, pool.name),
        when {
            pool.errors == ZfsPool.Errors.DATA -> stringResource(R.string.zfs_problem_data)
            pool.faultyDevices > 0 -> pluralStringResource(R.plurals.zfs_problem_devices, pool.faultyDevices, pool.faultyDevices)
            pool.errors == ZfsPool.Errors.DEVICES -> stringResource(R.string.zfs_problem_errors)
            else -> pool.state
        },
        textColor = Raid.colors.bad, leading = { IconDisc(R.drawable.ic_warning, container = Danger, content = Color.White) },
    )
    PoolRow(pool)
}
