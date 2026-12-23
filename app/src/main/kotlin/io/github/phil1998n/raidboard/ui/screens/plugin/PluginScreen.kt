// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.plugin

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.domain.PluginFeatureState.State
import io.github.phil1998n.raidboard.push.PushEntry
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.PluginWork
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.time.Instant

class PluginActions(
    val onConnect: (PushLevel) -> Unit,
    val onDisconnect: () -> Unit,
    val onTest: () -> Unit,
    val onSwitch: (PluginFeature, Boolean) -> Unit,
    val onHistory: () -> Unit,
    val onPlans: () -> Unit,
    val onUnraidNotifications: () -> Unit,
    val onUnraidPlugins: () -> Unit,
    val onProject: () -> Unit,
    val onRetry: () -> Unit,
    val onCheckCertificate: (ApiFailure) -> Unit,
    val onBack: () -> Unit,
)

/** Das freiwillige Raidboard-Plugin des Servers. Ohne Plugin steht hier nur, was es könnte. */
@Composable
fun PluginScreen(
    section: Section<PluginInfo>,
    /** Verbindung dieses Handys für Sofortmeldungen. */
    push: PushEntry?,
    notificationsAllowed: Boolean,
    viewOnly: Boolean,
    busy: PluginWork?,
    actions: PluginActions,
) {
    var choosingLevel by remember { mutableStateOf(false) }
    ScreenList {
        block("header") { SubpageHeader(stringResource(R.string.plugin), actions.onBack) }
        block("state") {
            SectionContent(section, actions.onRetry, actions.onCheckCertificate) { info ->
                when (info) {
                    PluginInfo.Missing -> MessageCard(R.drawable.ic_puzzle_piece, stringResource(R.string.plugin_missing), stringResource(R.string.plugin_missing_text)) {
                        PillButton(stringResource(R.string.plugin_project), actions.onProject, icon = R.drawable.ic_arrow_square_out)
                    }
                    PluginInfo.Unreadable -> MessageCard(R.drawable.ic_puzzle_piece, null, stringResource(R.string.plugin_unreadable)) {
                        PillButton(stringResource(R.string.retry), actions.onRetry, icon = R.drawable.ic_arrow_clockwise, busy = section.refreshing)
                    }
                    PluginInfo.AppTooOld -> MessageCard(R.drawable.ic_puzzle_piece, null, stringResource(R.string.plugin_app_too_old))
                    is PluginInfo.Ready -> StateCard(info.status)
                }
            }
        }
        val status = (section.data as? PluginInfo.Ready)?.status
        if (status != null) {
            block("push") { PushCard(status, push, notificationsAllowed, viewOnly, busy, actions) { choosingLevel = true } }
            block("pages") { PagesCard(status, viewOnly, actions) }
            functions(status, viewOnly, busy, actions)
        }
    }
    if (choosingLevel) LevelSheet(push?.level ?: PushLevel.WARNINGS, actions.onConnect) { choosingLevel = false }
}

@Composable
private fun StateCard(status: PluginStatus) = RaidCard {
    val stale = status.isStale(Instant.now())
    IconRow(
        stringResource(if (stale) R.string.plugin_stale else R.string.plugin_running),
        stringResource(R.string.plugin_version, status.version, recentText(status.time)),
        leading = { IconDisc(if (stale) R.drawable.ic_warning else R.drawable.ic_puzzle_piece) },
    )
    if (stale) Muted(stringResource(R.string.plugin_stale_text), color = Raid.colors.bad)
}

@Composable
private fun PagesCard(status: PluginStatus, viewOnly: Boolean, actions: PluginActions) = RaidCard {
    if (status.isOk(PluginFeature.HISTORY)) PageRow(R.string.history, stringResource(R.string.history_text), R.drawable.ic_chart_line, actions.onHistory)
    if (status.isOk(PluginFeature.SCHEDULE)) PageRow(R.string.plans, plansText(status.schedule), R.drawable.ic_calendar, actions.onPlans)
    PageRow(R.string.plugin_updates, updatesText(status), R.drawable.ic_arrow_clockwise, actions.onUnraidPlugins.takeUnless { viewOnly })
    status.updates?.available.orEmpty().forEach { plugin ->
        Column {
            Text(plugin.name, style = MaterialTheme.typography.titleSmall)
            Muted(stringResource(R.string.plugin_update_versions, plugin.installed, plugin.available.orEmpty()))
        }
    }
}

@Composable
private fun PageRow(title: Int, text: String?, icon: Int, onClick: (() -> Unit)?) = IconRow(
    stringResource(title), text,
    Modifier.clip(RoundedCornerShape(24.dp)).then(if (onClick != null) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier),
    leading = { IconDisc(icon) },
    trailing = { if (onClick != null) RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
)

@Composable
private fun plansText(schedule: Schedule?): String {
    val next = schedule?.nextPlan ?: return stringResource(R.string.plans_text)
    return stringResource(R.string.plans_next, planTitle(next), momentText(next.next, schedule.zone))
}

@Composable
private fun updatesText(status: PluginStatus): String {
    val updates = status.updates
    return when {
        updates?.checkedAt == null -> stringResource(R.string.plugin_updates_unchecked)
        updates.available.isEmpty() -> stringResource(R.string.plugin_updates_none, recentText(updates.checkedAt))
        else -> pluralStringResource(R.plurals.plugin_updates_available, updates.available.size, updates.available.size)
    }
}

@Composable
private fun PushCard(
    status: PluginStatus, push: PushEntry?, notificationsAllowed: Boolean, viewOnly: Boolean, busy: PluginWork?, actions: PluginActions, onConnect: () -> Unit,
) = RaidCard(gap = 18.dp) {
    val state = status.features[PluginFeature.PUSH]
    val free = !viewOnly && busy == null
    IconRow(stringResource(R.string.push), stringResource(R.string.push_text), leading = { IconDisc(R.drawable.ic_bell) })
    when {
        state == null || state.state == State.UNAVAILABLE || state.state == State.OFF -> Muted(featureText(state))
        push == null -> {
            Muted(stringResource(R.string.push_explained))
            if (viewOnly) Muted(stringResource(R.string.hint_view_only))
            else PillButton(stringResource(R.string.push_connect), onConnect, icon = R.drawable.ic_bell, enabled = free, busy = busy == PluginWork.PUSH)
        }
        else -> Connected(status, push, notificationsAllowed, viewOnly, busy, actions, onConnect)
    }
    if (state?.state == State.BLOCKED) {
        Muted(stringResource(R.string.plugin_reason_agents_off), color = Raid.colors.bad)
        if (!viewOnly) SoftButton(stringResource(R.string.watch_faster_open), actions.onUnraidNotifications, Modifier.fillMaxWidth(), R.drawable.ic_sliders_horizontal)
    } else if (push != null && (status.push?.warnings == false || status.push?.alerts == false)) {
        Muted(stringResource(R.string.push_levels_missing), color = Raid.colors.warning)
    }
}

@Composable
private fun Connected(
    status: PluginStatus, push: PushEntry, notificationsAllowed: Boolean, viewOnly: Boolean, busy: PluginWork?, actions: PluginActions, onConnect: () -> Unit,
) {
    val device = status.push?.devices?.firstOrNull { it.id == push.device }
    val connected = push.registered && device?.active == true
    val last = device?.last
    Text(
        when {
            !connected -> stringResource(if (push.registered) R.string.push_unknown_to_server else R.string.push_unfinished)
            last == null -> stringResource(R.string.push_connected)
            last.outcome == "sent" -> stringResource(R.string.push_last_sent, recentText(last.time))
            else -> stringResource(R.string.push_last_failed, recentText(last.time))
        },
        color = if (connected && (last == null || last.outcome == "sent")) Raid.colors.good else Raid.colors.bad, style = MaterialTheme.typography.titleSmall,
    )
    Muted(stringResource(push.level.label))
    if (!notificationsAllowed) Muted(stringResource(R.string.watch_blocked), color = Raid.colors.bad)
    if (viewOnly) return Muted(stringResource(R.string.hint_view_only))
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (connected) SoftButton(
            stringResource(R.string.watch_test), actions.onTest, Modifier.fillMaxWidth(), R.drawable.ic_bell, enabled = busy == null, busy = busy == PluginWork.TEST,
        )
        SoftButton(
            stringResource(if (connected) R.string.push_change_level else R.string.push_renew), onConnect, Modifier.fillMaxWidth(),
            if (connected) R.drawable.ic_sliders_horizontal else R.drawable.ic_arrow_clockwise, enabled = busy == null, busy = busy == PluginWork.PUSH,
        )
        SoftButton(stringResource(R.string.push_disconnect), actions.onDisconnect, Modifier.fillMaxWidth(), R.drawable.ic_x, enabled = busy == null, content = Raid.colors.bad)
    }
}

private val PushLevel.label: Int
    get() = when (this) {
        PushLevel.ALL -> R.string.push_level_all
        PushLevel.WARNINGS -> R.string.push_level_warnings
        PushLevel.ALERTS -> R.string.push_level_alerts
    }

@Composable
private fun LevelSheet(current: PushLevel, onChoose: (PushLevel) -> Unit, onDismiss: () -> Unit) = FloatingSheet(onDismiss) { close ->
    SheetTitle(stringResource(R.string.push_level_title), stringResource(R.string.push_level_text))
    Column {
        PushLevel.entries.forEach { level ->
            IconRow(
                stringResource(level.label), null,
                Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button) { close { onDismiss(); onChoose(level) } }.padding(vertical = 8.dp),
                leading = { IconDisc(if (level == PushLevel.ALL) R.drawable.ic_info else if (level == PushLevel.WARNINGS) R.drawable.ic_bell else R.drawable.ic_warning) },
                trailing = { if (level == current) RaidIcon(R.drawable.ic_check, size = 20.dp) },
            )
        }
    }
}

private fun LazyListScope.functions(status: PluginStatus, viewOnly: Boolean, busy: PluginWork?, actions: PluginActions) = block("functions") {
    SectionTitle(stringResource(R.string.plugin_functions), Modifier.padding(top = 8.dp, bottom = 14.dp))
    RaidCard(gap = 20.dp) {
        status.features.keys.sorted().forEach { feature ->
            val state = status.features[feature]
            val title = stringResource(feature.title)
            // Was der Server nicht hat, lässt sich auch nicht einschalten.
            if (feature.switchable && state?.state != State.UNAVAILABLE) SwitchRow(
                title, featureText(state), state?.state != State.OFF, !viewOnly && busy == null, { actions.onSwitch(feature, it) },
            ) else Column {
                Text(title, style = MaterialTheme.typography.titleSmall)
                Muted(featureText(state))
            }
        }
        Muted(stringResource(R.string.plugin_functions_text))
    }
}

private val PluginFeature.title: Int
    get() = when (this) {
        PluginFeature.PUSH -> R.string.push
        PluginFeature.HISTORY -> R.string.history
        PluginFeature.SCHEDULE -> R.string.plans
        PluginFeature.DISCOVERY -> R.string.plugin_discovery
        PluginFeature.SMART -> R.string.plugin_smart
        PluginFeature.UPDATES -> R.string.plugin_updates
        PluginFeature.GPU -> R.string.history_gpu
        PluginFeature.FANS -> R.string.fans
        PluginFeature.ZFS -> R.string.zfs
    }

@Composable
private fun featureText(state: PluginFeatureState?): String {
    val reason = state?.reason?.let(::pluginReason)
    if (reason != null) return stringResource(reason)
    return stringResource(
        when (state?.state) {
            State.OK -> R.string.plugin_state_ok
            State.OFF -> R.string.plugin_state_off
            State.WAITING -> R.string.plugin_state_waiting
            State.BLOCKED, State.ERROR -> R.string.plugin_state_error
            State.UNAVAILABLE, null -> R.string.plugin_state_unavailable
        },
    )
}
