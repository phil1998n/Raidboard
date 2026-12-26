// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid

/** Suchfeld mit einem Knopf für Filter oder Reihenfolge. */
@Composable
fun SearchField(query: String, onQuery: (String) -> Unit, label: String, filterLabel: String, filtered: Boolean, onFilter: () -> Unit) {
    val shape = RoundedCornerShape(30.dp)
    Row(
        Modifier.fillMaxWidth().softShadow(shape, Raid.colors.shadow).clip(shape).background(Raid.colors.card)
            .heightIn(min = 60.dp).padding(start = 22.dp, end = 5.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        RaidIcon(R.drawable.ic_magnifying_glass, tint = Raid.colors.muted)
        BasicTextField(
            query, onQuery, Modifier.weight(1f).semantics { contentDescription = label },
            textStyle = MaterialTheme.typography.labelLarge.copy(color = Raid.colors.text), singleLine = true,
            cursorBrush = SolidColor(Orange), keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search, autoCorrectEnabled = false),
        ) { field ->
            Box(Modifier.padding(vertical = 14.dp)) {
                if (query.isEmpty()) Text(label, color = Raid.colors.muted, style = MaterialTheme.typography.labelLarge)
                field()
            }
        }
        RoundButton(
            R.drawable.ic_sliders_horizontal, filterLabel, onFilter, size = 50.dp,
            container = if (filtered) Orange else Raid.colors.action, content = if (filtered) Ink else Raid.colors.onAction,
        )
    }
}
