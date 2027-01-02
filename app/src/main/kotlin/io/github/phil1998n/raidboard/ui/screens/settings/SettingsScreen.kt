// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.settings

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.AppLanguage
import io.github.phil1998n.raidboard.AppTheme
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.store.AppData
import io.github.phil1998n.raidboard.data.store.NavigationArea
import io.github.phil1998n.raidboard.domain.MacAddress
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.setup.InputField
import androidx.compose.ui.text.input.KeyboardType
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid

class SettingsActions(
    val onLock: (Boolean) -> Unit,
    val onViewOnly: (Boolean) -> Unit,
    val onAreaVisible: (NavigationArea, Boolean) -> Unit,
    val onAdd: () -> Unit,
    val onAddRemote: (Server) -> Unit,
    val onRemoveRemote: (Server) -> Unit,
    val onRemove: (Server) -> Unit,
    val onWake: (Server, List<MacAddress>) -> Unit,
    val onLanguage: (AppLanguage) -> Unit,
    val onTheme: (AppTheme) -> Unit,
    val onOverview: () -> Unit,
    val onCredits: () -> Unit,
    val onWatch: (() -> Unit)? = null,
    /** `null` ohne Server. */
    val onPlugin: (() -> Unit)? = null,
    /** `null`, wenn der Startbildschirm das nicht unterstützt. */
    val onAddWidget: (() -> Unit)? = null,
    val onAddTile: (() -> Unit)? = null,
    val onPrivacy: () -> Unit,
    val onLicenses: () -> Unit,
    val onBack: () -> Unit,
)

@Composable
fun SettingsScreen(
    data: AppData,
    lockAvailable: Boolean,
    language: AppLanguage,
    theme: AppTheme,
    version: String,
    actions: SettingsActions,
    modifier: Modifier = Modifier,
) {
    var choosingLanguage by remember { mutableStateOf(false) }
    var choosingTheme by remember { mutableStateOf(false) }
    var choosingAreas by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf<Server?>(null) }
    var waking by remember { mutableStateOf<Server?>(null) }
    ScreenList(modifier) {
        block("header") { SubpageHeader(stringResource(R.string.settings), actions.onBack) }
        block("serversTitle") { SectionTitle(stringResource(R.string.servers), Modifier.padding(top = 8.dp)) }
        data.servers.forEach { server -> block(server.id) { ServerCard(server, actions, data.wake[server.id]?.addresses.orEmpty().isNotEmpty(), { waking = server }) { removing = server } } }
        block("add") {
            if (data.servers.isEmpty()) Muted(stringResource(R.string.no_servers), Modifier.padding(bottom = 12.dp))
            PillButton(stringResource(R.string.welcome_add), actions.onAdd, icon = R.drawable.ic_plus)
        }
        block("security") {
            SectionTitle(stringResource(R.string.security), Modifier.padding(top = 8.dp, bottom = 14.dp))
            RaidCard(gap = 20.dp) {
                SwitchRow(
                    stringResource(R.string.setting_lock),
                    stringResource(if (lockAvailable) R.string.setting_lock_text else R.string.setting_lock_unavailable),
                    data.lockEnabled, lockAvailable || data.lockEnabled, actions.onLock,
                )
                SwitchRow(stringResource(R.string.setting_view_only), stringResource(R.string.setting_view_only_text), data.viewOnly, true, actions.onViewOnly)
            }
        }
        if (actions.onWatch != null) block("watch") {
            RaidCard {
                IconRow(
                    stringResource(R.string.watch), stringResource(R.string.watch_text),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = actions.onWatch),
                    leading = { IconDisc(R.drawable.ic_bell) },
                    trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
                )
            }
        }
        if (actions.onPlugin != null) block("plugin") {
            RaidCard {
                IconRow(
                    stringResource(R.string.plugin), stringResource(R.string.plugin_text),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = actions.onPlugin),
                    leading = { IconDisc(R.drawable.ic_puzzle_piece) },
                    trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
                )
            }
        }
        block("interface") {
            SectionTitle(stringResource(R.string.appearance), Modifier.padding(top = 8.dp, bottom = 14.dp))
            RaidCard {
                IconRow(
                    stringResource(R.string.theme), themeName(theme),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button) { choosingTheme = true },
                    leading = { IconDisc(themeIcon(theme)) },
                    trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
                )
                IconRow(
                    stringResource(R.string.nav_overview), stringResource(R.string.overview_edit_text),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = actions.onOverview),
                    leading = { IconDisc(R.drawable.ic_sliders_horizontal) },
                    trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
                )
                IconRow(
                    stringResource(R.string.language), languageName(language),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button) { choosingLanguage = true },
                    leading = { IconDisc(R.drawable.ic_translate) },
                    trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
                )
                IconRow(
                    stringResource(R.string.navigation_bar), stringResource(R.string.navigation_bar_text),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button) { choosingAreas = true },
                    leading = { IconDisc(R.drawable.ic_eye) },
                    trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
                )
                if (actions.onAddTile != null) IconRow(
                    stringResource(R.string.tile_add), stringResource(R.string.tile_add_text),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = actions.onAddTile),
                    leading = { IconDisc(R.drawable.ic_hard_drives) },
                    trailing = { RaidIcon(R.drawable.ic_plus, tint = Raid.colors.muted, size = 20.dp) },
                )
                if (actions.onAddWidget != null) IconRow(
                    stringResource(R.string.widget_add), stringResource(R.string.widget_add_text),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = actions.onAddWidget),
                    leading = { IconDisc(R.drawable.ic_house) },
                    trailing = { RaidIcon(R.drawable.ic_plus, tint = Raid.colors.muted, size = 20.dp) },
                )
            }
        }
        block("about") {
            SectionTitle(stringResource(R.string.about), Modifier.padding(top = 8.dp, bottom = 14.dp))
            RaidCard {
                Column {
                    Text(stringResource(R.string.app_name), style = MaterialTheme.typography.titleMedium)
                    Muted(stringResource(R.string.version, version))
                }
                Muted(stringResource(R.string.license))
                Muted(stringResource(R.string.disclaimer))
                IconRow(
                    stringResource(R.string.credits), stringResource(R.string.credits_text),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = actions.onCredits),
                    leading = { IconDisc(R.drawable.ic_heart) },
                    trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
                )
                IconRow(
                    stringResource(R.string.privacy), stringResource(R.string.privacy_text),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = actions.onPrivacy),
                    leading = { IconDisc(R.drawable.ic_shield_check) },
                    trailing = { RaidIcon(R.drawable.ic_arrow_square_out, tint = Raid.colors.muted, size = 20.dp) },
                )
                IconRow(
                    stringResource(R.string.licenses), stringResource(R.string.licenses_text),
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = actions.onLicenses),
                    leading = { IconDisc(R.drawable.ic_info) },
                    trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
                )
            }
        }
    }
    if (choosingLanguage) LanguageSheet(language, actions.onLanguage) { choosingLanguage = false }
    if (choosingTheme) ThemeSheet(theme, actions.onTheme) { choosingTheme = false }
    if (choosingAreas) NavigationSheet(data.hiddenAreas, actions.onAreaVisible) { choosingAreas = false }
    waking?.let { server -> WakeSheet(server.name, data.wake[server.id]?.addresses.orEmpty(), { actions.onWake(server, it) }) { waking = null } }
    removing?.let { server ->
        ConfirmSheet(
            stringResource(R.string.remove_server_title, server.name), stringResource(R.string.remove_server_text) +
                if (data.ssh[server.id]?.keyInstalled == true) " " + stringResource(R.string.remove_server_ssh) else "",
            stringResource(R.string.remove_server),
            onConfirm = { removing = null; actions.onRemove(server) }, onDismiss = { removing = null },
            icon = R.drawable.ic_trash, danger = true,
        )
    }
}

@Composable
private fun NavigationSheet(hidden: Set<NavigationArea>, onVisible: (NavigationArea, Boolean) -> Unit, onDismiss: () -> Unit) = FloatingSheet(onDismiss) { close ->
    SheetTitle(stringResource(R.string.navigation_bar), stringResource(R.string.navigation_bar_hint))
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        NavigationArea.entries.forEach { area ->
            val (name, text) = when (area) {
                NavigationArea.STORAGE -> R.string.nav_storage to R.string.area_storage_text
                NavigationArea.DOCKER -> R.string.nav_docker to R.string.area_docker_text
                NavigationArea.VMS -> R.string.nav_vms to R.string.area_vms_text
                NavigationArea.ADMIN -> R.string.nav_admin to R.string.area_admin_text
            }
            SwitchRow(stringResource(name), stringResource(text), area !in hidden, true, { onVisible(area, it) })
        }
    }
    PillButton(stringResource(R.string.done), { close(onDismiss) }, icon = R.drawable.ic_check)
}

@Composable
private fun ServerCard(server: Server, actions: SettingsActions, canWake: Boolean, onWake: () -> Unit, onRemove: () -> Unit) = RaidCard(Modifier.fillMaxWidth()) {
    Text(server.name, style = MaterialTheme.typography.titleLarge)
    AddressRow(R.drawable.ic_house, R.string.address_home, server.local)
    server.remote?.let { AddressRow(R.drawable.ic_globe, R.string.address_away, it) }
    IconRow(
        stringResource(R.string.wake_setting), stringResource(if (canWake) R.string.wake_setting_on else R.string.wake_setting_off),
        Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = onWake),
        leading = { IconDisc(R.drawable.ic_power) },
        trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
    )
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (server.remote == null) {
            SoftButton(stringResource(R.string.add_remote), { actions.onAddRemote(server) }, Modifier.fillMaxWidth(), R.drawable.ic_plus)
        } else {
            SoftButton(stringResource(R.string.remove_remote), { actions.onRemoveRemote(server) }, Modifier.fillMaxWidth(), R.drawable.ic_x)
        }
        SoftButton(stringResource(R.string.remove_server), onRemove, Modifier.fillMaxWidth(), R.drawable.ic_trash, content = Raid.colors.bad)
    }
}

/** Meist trägt sich die Adresse von selbst ein, sobald der Server einmal verbunden war. */
@Composable
private fun WakeSheet(serverName: String, known: List<MacAddress>, onSave: (List<MacAddress>) -> Unit, onDismiss: () -> Unit) = FloatingSheet(onDismiss) { close ->
    var text by remember { mutableStateOf(known.joinToString(", ")) }
    val entered = text.split(',', ';', ' ', '\n').filter(String::isNotBlank)
    val addresses = entered.mapNotNull(MacAddress::parse).distinct()
    val valid = addresses.size == entered.size
    val save = { if (valid) close { onDismiss(); if (addresses != known) onSave(addresses) } }
    SheetTitle(stringResource(R.string.wake_setting), stringResource(R.string.wake_setting_text, serverName))
    InputField(
        text, { text = it.take(200) }, stringResource(R.string.wake_address), KeyboardType.Ascii, save,
        error = if (valid) null else stringResource(R.string.wake_address_invalid), container = Raid.colors.soft,
    )
    Muted(stringResource(R.string.wake_setting_help))
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        PillButton(stringResource(R.string.save), save, icon = R.drawable.ic_check, enabled = valid)
        QuietButton(stringResource(R.string.cancel), { close(onDismiss) })
    }
}

@Composable
private fun AddressRow(icon: Int, label: Int, address: ServerAddress) = IconRow(
    stringResource(label), if (address.isEncrypted) address.url else address.url + "\n" + stringResource(R.string.unencrypted),
    leading = { IconDisc(icon) },
)

@Composable
fun ServerSheet(data: AppData, onSelect: (String) -> Unit, onAdd: () -> Unit, onSettings: () -> Unit, onDismiss: () -> Unit) = FloatingSheet(onDismiss) { close ->
    val activeId = data.activeServer?.id
    SheetTitle(stringResource(R.string.servers))
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        data.servers.forEach { server ->
            ServerRow(server.name, server.local.url.substringAfter("://"), server.id == activeId, R.drawable.ic_hard_drives) { close { onSelect(server.id) } }
        }
        ServerRow(stringResource(R.string.demo_server), stringResource(R.string.demo_text), activeId == Server.DEMO_ID, R.drawable.ic_flask) {
            close { onSelect(Server.DEMO_ID) }
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        PillButton(stringResource(R.string.welcome_add), { close(onAdd) }, icon = R.drawable.ic_plus)
        QuietButton(stringResource(R.string.settings), { close(onSettings) })
    }
}

@Composable
private fun ServerRow(name: String, text: String, selected: Boolean, icon: Int, onClick: () -> Unit) = IconRow(
    name, text, Modifier.clip(RoundedCornerShape(28.dp)).selectable(selected, role = Role.RadioButton, onClick = onClick).padding(vertical = 6.dp),
    leading = { if (selected) IconDisc(icon, container = Orange, content = Ink) else IconDisc(icon) },
    trailing = { if (selected) RaidIcon(R.drawable.ic_check, modifier = Modifier.padding(end = 6.dp)) },
)

@Composable
fun LicensesScreen(onBack: () -> Unit, modifier: Modifier = Modifier) {
    val resources = LocalResources.current
    val sections = remember(resources) {
        listOf(R.raw.licenses, R.raw.gpl).flatMap { file ->
            resources.openRawResource(file).bufferedReader().use { it.readText() }.split("\n\n")
        }
    }
    ScreenList(modifier, gap = 12.dp) {
        block("header") { SubpageHeader(stringResource(R.string.licenses), onBack) }
        sections.forEachIndexed { index, text ->
            block(index) {
                if (text.startsWith("# ")) SectionTitle(text.removePrefix("# "), Modifier.padding(top = 12.dp)) else Muted(text)
            }
        }
    }
}
