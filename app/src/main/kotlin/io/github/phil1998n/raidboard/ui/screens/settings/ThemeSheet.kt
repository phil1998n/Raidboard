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
import io.github.phil1998n.raidboard.AppTheme
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange

@Composable
fun themeName(theme: AppTheme): String = stringResource(
    when (theme) {
        AppTheme.SYSTEM -> R.string.theme_system
        AppTheme.LIGHT -> R.string.theme_light
        AppTheme.DARK -> R.string.theme_dark
    },
)

fun themeIcon(theme: AppTheme): Int = when (theme) {
    AppTheme.SYSTEM -> R.drawable.ic_circle_half
    AppTheme.LIGHT -> R.drawable.ic_sun
    AppTheme.DARK -> R.drawable.ic_moon
}

@Composable
fun ThemeSheet(selected: AppTheme, onSelect: (AppTheme) -> Unit, onDismiss: () -> Unit) = FloatingSheet(onDismiss) { close ->
    SheetTitle(stringResource(R.string.theme), stringResource(R.string.theme_text))
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        AppTheme.entries.forEach { theme ->
            val active = theme == selected
            IconRow(
                themeName(theme), null,
                Modifier.clip(RoundedCornerShape(28.dp))
                    .selectable(active, role = Role.RadioButton) { close { onDismiss(); if (!active) onSelect(theme) } }
                    .padding(vertical = 6.dp),
                leading = { if (active) IconDisc(themeIcon(theme), container = Orange, content = Ink) else IconDisc(themeIcon(theme)) },
                trailing = { if (active) RaidIcon(R.drawable.ic_check, modifier = Modifier.padding(end = 6.dp)) },
            )
        }
    }
}
