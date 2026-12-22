// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.admin

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.Allocation
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Share
import io.github.phil1998n.raidboard.domain.ShareExport
import io.github.phil1998n.raidboard.domain.ShareSettings
import io.github.phil1998n.raidboard.domain.ShareSettings.Secondary
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.setup.InputField
import io.github.phil1998n.raidboard.ui.state.ShareRules
import io.github.phil1998n.raidboard.ui.state.ShareUiState
import io.github.phil1998n.raidboard.ui.theme.Raid

@Composable
fun SharesScreen(
    shares: Section<List<Share>>, onShare: (Share) -> Unit, onNew: () -> Unit, onBack: () -> Unit, onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit, modifier: Modifier = Modifier,
) = ScreenList(modifier) {
    block("header") {
        SubpageHeader(stringResource(R.string.shares), onBack) { RoundButton(R.drawable.ic_plus, stringResource(R.string.share_new), onNew) }
    }
    block("shares") {
        SectionContent(shares, onRetry, onCheckCertificate) { list ->
            if (list.isEmpty()) MessageCard(R.drawable.ic_folder, null, stringResource(R.string.no_shares))
            else RaidCard(gap = 18.dp) {
                list.forEach { share ->
                    IconRow(
                        share.name, share.comment?.takeIf(String::isNotBlank) ?: stringResource(R.string.space_free, bytesText(share.freeBytes)),
                        Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button) { onShare(share) },
                        leading = { IconDisc(R.drawable.ic_folder) },
                    ) { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) }
                }
            }
        }
    }
}

class ShareActions(
    val onEdit: ((ShareSettings) -> ShareSettings) -> Unit,
    val onEditExport: ((ShareExport) -> ShareExport) -> Unit,
    val onSave: () -> Unit,
    val onReload: () -> Unit,
    val onMore: () -> Unit,
    val onBack: () -> Unit,
)

@Composable
fun ShareEditScreen(name: String?, state: ShareUiState, actions: ShareActions, modifier: Modifier = Modifier) {
    var leaving by remember { mutableStateOf(false) }
    // Bei einer neuen Freigabe zählt erst ein Name oder Kommentar als Eingabe.
    val unsaved = state.draft != null && !state.saved && if (state.isNew) state.draft.name.isNotEmpty() || state.draft.comment.isNotEmpty() else state.changed
    val leave = { if (unsaved) leaving = true else actions.onBack() }
    BackHandler(unsaved) { leaving = true }

    ScreenList(modifier.imePadding()) {
        block("header") { SubpageHeader(name ?: stringResource(R.string.share_new), leave) }
        val draft = state.draft
        if (draft == null) {
            block("loading") { SectionContent(Section<Unit>(failure = state.failure), actions.onReload) {} }
            return@ScreenList
        }
        block("general") {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (state.isNew) InputField(
                    draft.name, { text -> actions.onEdit { it.copy(name = text.trim().take(40)) } }, stringResource(R.string.share_name), KeyboardType.Ascii, {},
                    error = when (state.nameProblem) {
                        ShareRules.NameProblem.INVALID -> stringResource(R.string.share_name_invalid)
                        ShareRules.NameProblem.TAKEN -> stringResource(R.string.share_name_taken)
                        else -> null
                    },
                )
                InputField(draft.comment, { text -> actions.onEdit { it.copy(comment = ShareRules.comment(text)) } }, stringResource(R.string.share_comment), KeyboardType.Text, {})
            }
        }
        block("storage") { StorageCard(state, draft, actions) }
        if (draft.usesArray && !state.storage?.disks.isNullOrEmpty()) block("array") { ArrayCard(state, draft, actions) }
        block("smb") { NetworkCard(state, actions) }
        if (!state.isNew) block("more") {
            RaidCard { LinkRow(R.drawable.ic_browser, R.string.share_more, R.string.share_more_text, actions.onMore) }
        }
        block("save") {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                state.failure?.let {
                    Text(it.text(LocalContext.current), Modifier.semantics { liveRegion = LiveRegionMode.Polite }, color = Raid.colors.bad, style = MaterialTheme.typography.bodyMedium)
                }
                if (state.failure is ApiFailure.ChangedMeanwhile || state.failure is ApiFailure.NotApplied) {
                    QuietButton(stringResource(R.string.retry), actions.onReload)
                }
                PillButton(
                    stringResource(if (state.isNew) R.string.create else R.string.save), actions.onSave, icon = R.drawable.ic_check,
                    enabled = state.changed && state.nameProblem == null, busy = state.saving,
                )
            }
        }
    }
    if (leaving) FloatingSheet({ leaving = false }) { close ->
        SheetTitle(stringResource(R.string.discard_title))
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            PillButton(stringResource(R.string.discard), { close { leaving = false; actions.onBack() } }, icon = R.drawable.ic_trash, colors = Pills.danger)
            QuietButton(stringResource(R.string.cancel), { close { leaving = false } })
        }
    }
}

@Composable
private fun StorageCard(state: ShareUiState, draft: ShareSettings, actions: ShareActions) = RaidCard {
    val array = stringResource(R.string.array)
    val none = stringResource(R.string.share_none)
    val hasArray = !state.storage?.disks.isNullOrEmpty()
    SectionTitle(stringResource(R.string.share_storage))
    // Der gespeicherte Pool bleibt wählbar, auch wenn er gerade fehlt.
    val pools = (state.pools + listOfNotNull(draft.primaryPool)).distinct()
    ChoiceRow<String?>(
        R.string.share_primary, draft.primaryPool ?: array,
        (if (hasArray || draft.primaryPool == null) listOf(Choice(array, null)) else emptyList()) + pools.map { Choice(it, it) },
    ) { pool ->
        actions.onEdit {
            val secondary = if (pool == null || it.secondary == Secondary.Pool(pool)) Secondary.None else it.secondary
            it.copy(primaryPool = pool, secondary = secondary, moverToPrimary = it.moverToPrimary && secondary != Secondary.None)
        }
    }
    if (draft.primaryPool != null) {
        fun label(secondary: Secondary) = when (secondary) {
            Secondary.None -> none
            Secondary.Array -> array
            is Secondary.Pool -> secondary.name
        }
        val options = listOf(Secondary.None) + listOfNotNull(Secondary.Array.takeIf { hasArray }) + (pools - draft.primaryPool).map(Secondary::Pool)
        ChoiceRow(R.string.share_secondary, label(draft.secondary), options.map { Choice(label(it), it) }) { choice ->
            actions.onEdit { it.copy(secondary = choice, moverToPrimary = it.moverToPrimary && choice != Secondary.None) }
        }
        if (draft.secondary != Secondary.None) {
            val toSecondary = stringResource(R.string.share_mover_to, label(draft.secondary))
            val toPrimary = stringResource(R.string.share_mover_to, draft.primaryPool)
            ChoiceRow(R.string.share_mover, if (draft.moverToPrimary) toPrimary else toSecondary, listOf(Choice(toSecondary, false), Choice(toPrimary, true))) { choice ->
                actions.onEdit { it.copy(moverToPrimary = choice) }
            }
        }
    }
    FloorField(draft, actions)
}

/** Anzeige in GB. Solange niemand tippt, bleibt der genaue Wert in Kilobyte erhalten. */
@Composable
private fun FloorField(draft: ShareSettings, actions: ShareActions) {
    var typed by remember(draft.primaryPool) { mutableStateOf<String?>(null) }
    val shown = typed ?: (draft.floorKilobytes / KILOBYTES_PER_GIGABYTE).toString()
    val invalid = typed != null && typed?.toLongOrNull() == null
    InputField(
        shown,
        { text ->
            typed = text.filter(Char::isDigit).take(7)
            typed?.toLongOrNull()?.let { gigabytes -> actions.onEdit { it.copy(floorKilobytes = gigabytes * KILOBYTES_PER_GIGABYTE) } }
        },
        stringResource(R.string.share_floor), KeyboardType.Number, {},
        error = if (invalid) stringResource(R.string.share_floor_invalid) else null, container = Raid.colors.soft,
    )
}

@Composable
private fun ArrayCard(state: ShareUiState, draft: ShareSettings, actions: ShareActions) = RaidCard {
    SectionTitle(stringResource(R.string.share_disks))
    val allocations = listOf(
        Choice(stringResource(R.string.share_high_water), Allocation.HIGH_WATER, stringResource(R.string.share_high_water_text)),
        Choice(stringResource(R.string.share_fill_up), Allocation.FILL_UP),
        Choice(stringResource(R.string.share_most_free), Allocation.MOST_FREE),
    )
    ChoiceRow(R.string.share_allocation, allocations.first { it.value == draft.allocation }.label, allocations) { choice -> actions.onEdit { it.copy(allocation = choice) } }
    val splits = listOf(Choice(stringResource(R.string.share_split_any), "")) +
        ('1'..'5').map { Choice(stringResource(R.string.share_split_levels, it.toString()), it.toString()) } +
        Choice(stringResource(R.string.share_split_never), "0")
    ChoiceRow(R.string.share_split, splits.firstOrNull { it.value == draft.splitLevel }?.label ?: draft.splitLevel, splits) { choice -> actions.onEdit { it.copy(splitLevel = choice) } }
    val disks = (state.storage?.disks.orEmpty().map { it.name } + draft.include + draft.exclude).distinct()
    DiskChips(R.string.share_include, R.string.share_include_text, disks, draft.include) { disk, on ->
        actions.onEdit { it.copy(include = if (on) it.include + disk else it.include - disk, exclude = it.exclude - disk) }
    }
    DiskChips(R.string.share_exclude, null, disks, draft.exclude) { disk, on ->
        actions.onEdit { it.copy(exclude = if (on) it.exclude + disk else it.exclude - disk, include = it.include - disk) }
    }
}

@Composable
private fun DiskChips(title: Int, text: Int?, disks: List<String>, selected: Set<String>, onToggle: (String, Boolean) -> Unit) =
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(stringResource(title), style = MaterialTheme.typography.titleMedium)
        if (text != null) Muted(stringResource(text))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            disks.forEach { disk ->
                val on = disk in selected
                Box(
                    Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(24.dp)).background(if (on) Raid.colors.action else Raid.colors.soft)
                        .toggleable(on, role = Role.Checkbox) { onToggle(disk, it) }.padding(horizontal = 18.dp, vertical = 8.dp),
                    Alignment.Center,
                ) { Text(disk, color = if (on) Raid.colors.onAction else Raid.colors.text, style = MaterialTheme.typography.labelMedium) }
            }
        }
    }

@Composable
private fun NetworkCard(state: ShareUiState, actions: ShareActions) = RaidCard {
    SectionTitle(stringResource(R.string.share_smb))
    val export = state.draftExport
    if (export == null) {
        Muted(stringResource(if (state.isNew) R.string.share_smb_new else R.string.share_smb_off))
        return@RaidCard
    }
    val hidden = export.enabled && !export.visible
    SwitchRow(stringResource(R.string.share_exported), stringResource(R.string.share_exported_text), export.enabled, true, { on -> actions.onEditExport { it.with(on, hidden) } })
    if (!export.enabled) return@RaidCard
    SwitchRow(stringResource(R.string.share_hidden), stringResource(R.string.share_hidden_text), hidden, true, { on -> actions.onEditExport { it.with(true, on) } })
    val levels = listOf(
        Choice(stringResource(R.string.share_public), ShareExport.Security.PUBLIC, stringResource(R.string.share_public_text)),
        Choice(stringResource(R.string.share_secure), ShareExport.Security.SECURE, stringResource(R.string.share_secure_text)),
        Choice(stringResource(R.string.share_private), ShareExport.Security.PRIVATE, stringResource(R.string.share_private_text)),
    )
    ChoiceRow(R.string.share_security, levels.first { it.value == export.security }.label, levels) { choice -> actions.onEditExport { it.copy(security = choice) } }
}

private class Choice<out T>(val label: String, val value: T, val text: String? = null)

/** Zeile mit dem aktuellen Wert, Tippen öffnet die Auswahl. */
@Composable
private fun <T> ChoiceRow(title: Int, current: String, choices: List<Choice<T>>, onChoose: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(18.dp)).clickable(role = Role.Button) { open = true },
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Muted(stringResource(title))
            Text(current, style = MaterialTheme.typography.titleMedium)
        }
        RaidIcon(R.drawable.ic_caret_down, tint = Raid.colors.muted, size = 20.dp)
    }
    if (open) FloatingSheet({ open = false }) { close ->
        SheetTitle(stringResource(title))
        Column {
            choices.forEach { choice ->
                IconRow(
                    choice.label, choice.text,
                    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button) { close { open = false; onChoose(choice.value) } }.heightIn(min = 56.dp).padding(horizontal = 6.dp, vertical = 6.dp),
                    leading = {},
                ) { if (choice.label == current) RaidIcon(R.drawable.ic_check) }
            }
        }
    }
}

private const val KILOBYTES_PER_GIGABYTE = 1_000_000L
