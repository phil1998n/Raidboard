// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect

/** Sperrt Bildschirmfotos, solange diese Stelle der Oberfläche zu sehen ist. Hebt die Sperre genau einmal wieder auf. */
@Composable
fun ProtectScreen(protectScreen: (Boolean) -> Unit) = DisposableEffect(Unit) {
    protectScreen(true)
    onDispose { protectScreen(false) }
}
