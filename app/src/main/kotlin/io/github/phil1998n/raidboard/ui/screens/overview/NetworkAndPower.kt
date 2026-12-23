// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.overview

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
import io.github.phil1998n.raidboard.domain.NetworkInterface
import io.github.phil1998n.raidboard.domain.UpsStatus
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Danger
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.time.Duration

/** Der Anschluss, über den der Server im Netz hängt. Bei einer Brücke zählt die Brücke, nicht die Karte darunter. */
internal fun mainInterface(all: List<NetworkInterface>): NetworkInterface? =
    listOf("br0", "bond0", "eth0").firstNotNullOfOrNull { name -> all.firstOrNull { it.name == name && it.address != null } }
        ?: all.firstOrNull { it.address != null }

/** Bis zum zweiten Messwert steht hier ein Platzhalter, keine erfundene Null. */
@Composable
private fun rateText(bytesPerSecond: Long?): String = bytesPerSecond?.let { stringResource(R.string.per_second, bytesText(it)) } ?: "…"

@Composable
private fun Rates(network: NetworkInterface) = Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
    Fact(stringResource(R.string.receiving), rateText(network.receivingPerSecond), Modifier.weight(1f))
    Fact(stringResource(R.string.sending), rateText(network.sendingPerSecond), Modifier.weight(1f))
}

@Composable
internal fun NetworkCard(network: NetworkInterface, onClick: () -> Unit) = RaidCard(onClick = onClick) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.network), style = MaterialTheme.typography.titleLarge)
            Muted(listOfNotNull(network.name, network.address).joinToString(", "))
        }
        RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp)
    }
    Rates(network)
}

@Composable
fun NetworkScreen(section: Section<List<NetworkInterface>>, onBack: () -> Unit, onRetry: () -> Unit, onCheckCertificate: (ApiFailure) -> Unit) = ScreenList {
    block("header") { SubpageHeader(stringResource(R.string.network), onBack) }
    block("networks") {
        SectionContent(section, onRetry, onCheckCertificate) { all ->
            if (all.isEmpty()) MessageCard(R.drawable.ic_globe, null, stringResource(R.string.no_networks))
            all.forEach { network ->
                RaidCard {
                    IconRow(
                        network.name,
                        listOfNotNull(
                            network.address,
                            network.megabitsPerSecond?.let { linkText(it) },
                            stringResource(R.string.network_down).takeIf { network.up == false },
                        ).joinToString(", ").ifEmpty { null },
                        leading = { IconDisc(R.drawable.ic_globe) },
                    )
                    if (network.up != false) Rates(network)
                    Muted(stringResource(R.string.network_total, bytesText(network.receivedBytes), bytesText(network.sentBytes)))
                }
            }
        }
    }
}

@Composable
private fun linkText(megabits: Int): String =
    if (megabits >= 1000) stringResource(R.string.gigabit, String.format(currentLocale(), if (megabits % 1000 == 0) "%.0f" else "%.1f", megabits / 1000.0))
    else stringResource(R.string.megabit, megabits)

/** Akkuzustand und Spannung lässt die Karte weg: Dort trägt die API feste Werte ein, wenn die USV nichts meldet. */
@Composable
internal fun UpsCard(ups: UpsStatus) = RaidCard {
    val state = when (ups.state) {
        UpsStatus.State.ONLINE -> stringResource(R.string.ups_online)
        UpsStatus.State.ON_BATTERY -> stringResource(R.string.ups_on_battery)
        UpsStatus.State.LOW_BATTERY -> stringResource(R.string.ups_low_battery)
        UpsStatus.State.REPLACE_BATTERY -> stringResource(R.string.ups_replace_battery)
        UpsStatus.State.DISCONNECTED -> stringResource(R.string.ups_disconnected)
        UpsStatus.State.UNKNOWN -> ups.rawState
    }
    val (disc, onDisc) = when (ups.state) {
        UpsStatus.State.ONLINE, UpsStatus.State.UNKNOWN -> Raid.colors.soft to Raid.colors.text
        UpsStatus.State.LOW_BATTERY -> Danger to Color.White
        else -> Orange to Ink
    }
    IconRow(stringResource(R.string.ups), listOf(state, ups.name).filter(String::isNotBlank).joinToString(", "), leading = { IconDisc(R.drawable.ic_lightning, container = disc, content = onDisc) })
    if (ups.chargePercent != null || ups.runtimeSeconds != null) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
        ups.chargePercent?.let { Fact(stringResource(R.string.ups_charge), percentText(it.toDouble()), Modifier.weight(1f)) }
        ups.runtimeSeconds?.let { Fact(stringResource(R.string.ups_runtime), durationText(Duration.ofSeconds(it.toLong())), Modifier.weight(1f)) }
    }
    ups.loadPercent?.let {
        val load = percentText(it.toDouble())
        Muted(if (ups.watts != null) stringResource(R.string.ups_load_watts, load, ups.watts) else stringResource(R.string.ups_load, load))
    }
}

/** Die Werte des NUT-Plugins gibt es nur mit der Anmeldung als root. */
@Composable
internal fun UpsAccessCard(onSetUp: () -> Unit) = RaidCard {
    IconRow(stringResource(R.string.ups), stringResource(R.string.ups_nut_access), leading = { IconDisc(R.drawable.ic_lightning) })
    SoftButton(stringResource(R.string.power_set_up), onSetUp, Modifier.fillMaxWidth(), R.drawable.ic_key)
}
