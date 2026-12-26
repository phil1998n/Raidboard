// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.admin

import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Disk
import io.github.phil1998n.raidboard.domain.SmartAttribute
import io.github.phil1998n.raidboard.domain.SmartReport
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Raid

/** Was die wichtigsten Werte bedeuten. [ids] sind die Nummern bei SATA, [names] die Namen bei NVMe und SAS. */
private enum class Known(val label: Int, val meaning: Int?, val ids: Set<Int>, vararg val names: String) {
    REPLACED(R.string.smart_replaced, R.string.smart_replaced_text, setOf(5), "elements in grown defect list"),
    PENDING(R.string.smart_pending, R.string.smart_pending_text, setOf(197)),
    UNREADABLE(R.string.smart_unreadable, R.string.smart_unreadable_text, setOf(187, 198), "media and data integrity errors"),
    TRANSFER(R.string.smart_transfer, R.string.smart_transfer_text, setOf(199)),
    WORN(R.string.smart_worn, R.string.smart_worn_text, emptySet(), "percentage used"),
    SPARE(R.string.smart_spare, R.string.smart_spare_text, emptySet(), "available spare"),
    HOURS(R.string.smart_hours, null, setOf(9), "power on hours"),
    TEMPERATURE(R.string.smart_temperature, null, setOf(194), "temperature", "current drive temperature"),
}

private val SmartAttribute.known: Known?
    get() {
        val plain = name.lowercase().replace('_', ' ').replace('-', ' ')
        return Known.entries.firstOrNull { if (id != null) id in it.ids else plain in it.names }
    }

@Composable
private fun SmartAttribute.color(): Color = when (level) {
    SmartAttribute.Level.CRITICAL -> Raid.colors.bad
    SmartAttribute.Level.WARNING -> Raid.colors.warning
    SmartAttribute.Level.NORMAL -> Raid.colors.text
}

/** Manche Platten hängen an Temperatur und Betriebsstunden noch weitere Zahlen an. */
private fun SmartAttribute.reading(known: Known): String {
    val number = Regex("\\d[\\d,]*").find(raw)?.value?.replace(",", "") ?: return raw
    return when (known) {
        Known.TEMPERATURE -> "$number °C"
        Known.HOURS -> "$number h"
        else -> raw
    }
}

@Composable
fun SmartScreen(
    disk: Disk,
    report: Section<SmartReport>,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    onBack: () -> Unit,
    /** `null`, wenn die Platte läuft oder sich gerade nicht wecken lässt. */
    onWake: (() -> Unit)?,
    waking: Boolean,
    modifier: Modifier = Modifier,
) = ScreenList(modifier) {
    block("header") {
        SubpageHeader(diskLabel(disk.name), onBack) {
            if (report.data != null) RoundButton(R.drawable.ic_arrow_clockwise, stringResource(R.string.smart_reload), onRetry, enabled = !report.refreshing)
        }
    }
    val data = report.data
    block("report") {
        SectionContent(report, onRetry, onCheckCertificate) { smart ->
            if (smart.isEmpty) MessageCard(
                if (disk.spinning == false) R.drawable.ic_moon else R.drawable.ic_hard_drive, null,
                stringResource(if (disk.spinning == false) R.string.smart_asleep else R.string.smart_none),
                actions = if (onWake == null) null else {
                    { PillButton(stringResource(R.string.disk_wake), onWake, icon = R.drawable.ic_sun, busy = waking) }
                },
            ) else Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Verdict(smart)
                smart.readAt?.let { Muted(stringResource(R.string.smart_kept, recentText(it))) }
            }
        }
    }
    if (data == null || data.attributes.isEmpty()) return@ScreenList
    val important = data.attributes.mapNotNull { attribute -> attribute.known?.let { it to attribute } }.sortedBy { it.first.ordinal }
    if (important.isNotEmpty()) block("important") {
        RaidCard(gap = 18.dp) {
            SectionTitle(stringResource(R.string.smart_important))
            important.forEach { (known, attribute) ->
                Reading(stringResource(known.label), attribute.reading(known), attribute.color(), known.meaning?.let { stringResource(it) })
            }
        }
    }
    block("all") {
        RaidCard(gap = 14.dp) {
            SectionTitle(stringResource(R.string.smart_all))
            data.attributes.forEach { attribute ->
                val limits = if (attribute.value == null || attribute.threshold == null) null
                else stringResource(R.string.smart_limits, attribute.value, attribute.worst ?: attribute.value, attribute.threshold)
                Reading(listOfNotNull(attribute.id, attribute.name).joinToString(" "), attribute.raw, attribute.color(), limits)
            }
        }
    }
}

@Composable
private fun Verdict(smart: SmartReport) = RaidCard(Modifier.fillMaxWidth()) {
    val noticed = smart.attributes.any { it.level != SmartAttribute.Level.NORMAL }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Muted(stringResource(R.string.smart_verdict))
        Text(
            stringResource(
                when (smart.passed) {
                    true -> R.string.smart_passed
                    false -> R.string.smart_failed
                    null -> R.string.unknown
                },
            ),
            color = if (smart.passed == false) Raid.colors.bad else Raid.colors.text, style = MaterialTheme.typography.displaySmall,
        )
        if (smart.passed == false) Text(stringResource(R.string.smart_failed_text), color = Raid.colors.bad, style = MaterialTheme.typography.bodyLarge)
        else if (noticed) Text(stringResource(R.string.smart_noticed), color = Raid.colors.warning, style = MaterialTheme.typography.bodyLarge)
    }
    smart.model?.let { Detail(R.string.smart_model, it) }
    smart.serial?.let { Detail(R.string.smart_serial, it) }
    smart.firmware?.let { Detail(R.string.smart_firmware, it) }
}

@Composable
private fun Reading(name: String, value: String, color: Color, text: String?) = Row(
    Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
) {
    Column(Modifier.weight(1f)) {
        Text(name, style = MaterialTheme.typography.titleSmall)
        if (text != null) Muted(text)
    }
    Text(value, Modifier.widthIn(max = 150.dp), color = color, style = MaterialTheme.typography.titleMedium)
}
