// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.lock

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.components.PillButton
import io.github.phil1998n.raidboard.ui.components.Pills
import io.github.phil1998n.raidboard.ui.screens.setup.NightPage

@Composable
fun LockScreen(onUnlock: () -> Unit, modifier: Modifier = Modifier) =
    NightPage(stringResource(R.string.locked_title), stringResource(R.string.locked_text), modifier) {
        PillButton(stringResource(R.string.unlock), onUnlock, icon = R.drawable.ic_fingerprint, colors = Pills.orange)
    }
