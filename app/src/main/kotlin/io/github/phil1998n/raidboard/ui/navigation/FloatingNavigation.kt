// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.navigation

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.data.store.NavigationArea
import io.github.phil1998n.raidboard.ui.components.RaidIcon
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid

/** [area] ist `null`, wenn sich der Bereich nicht ausblenden lässt. */
class Tab(val route: Any, val label: Int, val icon: Int, val area: NavigationArea? = null)

/** Platz, den die Navigation über der Systemleiste braucht. */
val NavigationSpace = 84.dp

/** Schwebende Navigation. Nur der aktive Bereich zeigt seinen Namen, die anderen sind für Bedienungshilfen beschriftet. */
@Composable
fun FloatingNavigation(tabs: List<Tab>, isSelected: (Tab) -> Boolean, onSelect: (Tab) -> Unit, modifier: Modifier = Modifier) {
    val background = Raid.colors.background
    Box(
        modifier.fillMaxWidth()
            .background(Brush.verticalGradient(0f to background.copy(alpha = 0f), .55f to background.copy(alpha = .94f), 1f to background.copy(alpha = .94f)))
            .windowInsetsPadding(WindowInsets.navigationBars.only(WindowInsetsSides.Bottom))
            .padding(start = 16.dp, top = 44.dp, end = 16.dp, bottom = 16.dp),
        Alignment.Center,
    ) {
        Row(
            Modifier.widthIn(max = 420.dp).fillMaxWidth().clip(RoundedCornerShape(34.dp)).background(Raid.colors.navigation).padding(7.dp).selectableGroup(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            tabs.forEach { tab ->
                val selected = isSelected(tab)
                val label = stringResource(tab.label)
                Row(
                    (if (selected) Modifier else Modifier.weight(1f))
                        .heightIn(min = 54.dp).clip(RoundedCornerShape(27.dp))
                        .background(if (selected) Orange else Color.Transparent)
                        .selectable(selected, role = Role.Tab) { onSelect(tab) }
                        .then(if (selected) Modifier.padding(start = 14.dp, end = 16.dp) else Modifier.semantics { contentDescription = label }),
                    Arrangement.spacedBy(9.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
                ) {
                    RaidIcon(tab.icon, tint = if (selected) Ink else Color.White)
                    if (selected) Text(label, color = Ink, style = MaterialTheme.typography.titleMedium, maxLines = 1)
                }
            }
        }
    }
}
