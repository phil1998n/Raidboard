// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.admin

import androidx.annotation.DrawableRes
import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Raid

class AdminActions(
    val onSignIn: () -> Unit,
    val onSignOut: () -> Unit,
    val onShares: () -> Unit,
    val onFiles: () -> Unit,
    val onTerminal: () -> Unit,
    /** `null`, wenn auf diesem Handy kein Schlüssel eingerichtet ist. */
    val onForgetKey: (() -> Unit)?,
    val onSettings: () -> Unit,
    val onTools: () -> Unit,
    val onPage: (WebPage) -> Unit,
)

enum class AdminAccess { VIEW_ONLY, SIGNED_OUT, REMEMBERED, SIGNED_IN }

@Composable
fun AdminScreen(serverName: String, access: AdminAccess, actions: AdminActions, modifier: Modifier = Modifier) = ScreenList(modifier) {
    block("header") { ScreenHeader(stringResource(R.string.nav_admin), stringResource(R.string.admin_subtitle, serverName)) }
    if (access == AdminAccess.VIEW_ONLY) {
        block("view-only") { MessageCard(R.drawable.ic_eye, null, stringResource(R.string.admin_view_only)) }
        return@ScreenList
    }
    block("access") {
        RaidCard {
            val signedOut = access == AdminAccess.SIGNED_OUT
            IconRow(
                stringResource(if (signedOut) R.string.admin_not_signed_in else R.string.admin_signed_in),
                stringResource(R.string.admin_sign_in_needed).takeIf { signedOut } ?: stringResource(R.string.admin_remembered).takeIf { access == AdminAccess.REMEMBERED },
                leading = { IconDisc(R.drawable.ic_key) },
            )
            if (signedOut) PillButton(stringResource(R.string.sign_in), actions.onSignIn) else SoftButton(stringResource(R.string.sign_out), actions.onSignOut)
        }
    }
    block("server") {
        Group(R.string.admin_server) {
            LinkRow(R.drawable.ic_folder, R.string.shares, R.string.shares_text, actions.onShares)
            LinkRow(R.drawable.ic_file_text, R.string.files, R.string.files_text, actions.onFiles)
            LinkRow(R.drawable.ic_terminal_window, R.string.terminal, R.string.terminal_text, actions.onTerminal)
            PageRow(AdminPages.drives, actions.onPage)
            PageRow(AdminPages.users, actions.onPage)
        }
    }
    block("software") {
        Group(R.string.admin_software) {
            listOf(AdminPages.apps, AdminPages.docker, AdminPages.vms, AdminPages.plugins).forEach { PageRow(it, actions.onPage) }
        }
    }
    block("system") {
        Group(R.string.admin_system) {
            LinkRow(R.drawable.ic_gear_six, R.string.server_settings, R.string.server_settings_text, actions.onSettings)
            LinkRow(R.drawable.ic_wrench, R.string.tools, R.string.tools_text, actions.onTools)
            PageRow(AdminPages.everything, actions.onPage)
            if (actions.onForgetKey != null) LinkRow(R.drawable.ic_trash, R.string.ssh_forget_key, R.string.ssh_forget_key_text, actions.onForgetKey)
        }
    }
}

/** Liste von Seiten der Weboberfläche, in Gruppen. */
@Composable
fun PageListScreen(@StringRes title: Int, groups: List<PageGroup>, onPage: (WebPage) -> Unit, onBack: () -> Unit, modifier: Modifier = Modifier) = ScreenList(modifier) {
    block("header") { SubpageHeader(stringResource(title), onBack) }
    groups.forEach { group ->
        block(group.pages.first().path) {
            if (group.title == null) RaidCard { group.pages.forEach { PageRow(it, onPage) } }
            else Group(group.title) { group.pages.forEach { PageRow(it, onPage) } }
        }
    }
}

@Composable
private fun Group(@StringRes title: Int, content: @Composable () -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
    SectionTitle(stringResource(title), Modifier.padding(top = 8.dp))
    RaidCard { content() }
}

@Composable
private fun PageRow(page: WebPage, onPage: (WebPage) -> Unit) = LinkRow(page.icon, page.title, page.text) { onPage(page) }

@Composable
internal fun LinkRow(@DrawableRes icon: Int, @StringRes title: Int, @StringRes text: Int?, onClick: () -> Unit) = IconRow(
    stringResource(title), text?.let { stringResource(it) },
    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = onClick),
    leading = { IconDisc(icon) },
) { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) }
