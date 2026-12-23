// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.settings

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Raid

/** Enthält die rechtlichen Hinweise nach Abschnitt 5d und 7b der GPL. Sie dürfen in Ableitungen nicht entfallen. */
@Composable
fun CreditsScreen(onProject: () -> Unit, onLicenses: () -> Unit, onBack: () -> Unit, modifier: Modifier = Modifier) = ScreenList(modifier) {
    block("header") { SubpageHeader(stringResource(R.string.credits), onBack) }
    block("author") {
        RaidCard(Modifier.fillMaxWidth()) {
            Column {
                Muted(stringResource(R.string.credits_role))
                Text(stringResource(R.string.credits_author), style = MaterialTheme.typography.headlineMedium)
            }
            PillButton(stringResource(R.string.credits_project), onProject, icon = R.drawable.ic_arrow_square_out)
            Muted(stringResource(R.string.credits_project_text))
        }
    }
    block("license") {
        RaidCard(Modifier.fillMaxWidth()) {
            Text(stringResource(R.string.credits_copyright, stringResource(R.string.credits_author)), style = MaterialTheme.typography.titleMedium)
            Muted(stringResource(R.string.credits_license))
            Muted(stringResource(R.string.credits_warranty))
            LinkRow(R.drawable.ic_info, R.string.licenses, R.string.licenses_text, R.drawable.ic_caret_right, onLicenses)
        }
    }
    block("thanks") {
        SectionTitle(stringResource(R.string.credits_thanks), Modifier.padding(top = 8.dp, bottom = 14.dp))
        RaidCard(Modifier.fillMaxWidth()) { Muted(stringResource(R.string.credits_thanks_text)) }
    }
}

@Composable
private fun LinkRow(icon: Int, title: Int, text: Int, trailing: Int, onClick: () -> Unit) = IconRow(
    stringResource(title), stringResource(text),
    Modifier.clip(RoundedCornerShape(24.dp)).clickable(role = Role.Button, onClick = onClick),
    leading = { IconDisc(icon) },
    trailing = { RaidIcon(trailing, tint = Raid.colors.muted, size = 20.dp) },
)
