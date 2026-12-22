// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.AppLanguage
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange

@Composable
fun languageName(language: AppLanguage): String = language.label ?: stringResource(R.string.language_system)

@Composable
fun LanguageSheet(selected: AppLanguage, onSelect: (AppLanguage) -> Unit, onDismiss: () -> Unit) = FloatingSheet(onDismiss) { close ->
    SheetTitle(stringResource(R.string.language), stringResource(R.string.language_text))
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        AppLanguage.entries.forEach { language ->
            val active = language == selected
            IconRow(
                languageName(language), null,
                Modifier.clip(RoundedCornerShape(28.dp))
                    .selectable(active, role = Role.RadioButton) { close { onDismiss(); if (!active) onSelect(language) } }
                    .padding(vertical = 6.dp),
                leading = {
                    if (active) IconDisc(R.drawable.ic_translate, container = Orange, content = Ink) else IconDisc(R.drawable.ic_translate)
                },
                trailing = { if (active) RaidIcon(R.drawable.ic_check, modifier = Modifier.padding(end = 6.dp)) },
            )
        }
    }
}
