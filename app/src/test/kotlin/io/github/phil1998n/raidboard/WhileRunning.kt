// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md
package io.github.phil1998n.raidboard

import androidx.compose.ui.test.junit4.ComposeTestRule
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async

/**
 * Für alles, was die laufende App mitbenutzt. `runBlocking` hielte den Haupt-Thread an, und wer dort gerade eine Sperre
 * hält, etwa beim Speichern, gäbe sie nie wieder her.
 */
@OptIn(ExperimentalCoroutinesApi::class)
fun <T> ComposeTestRule.whileRunning(work: suspend () -> T): T {
    val result = CoroutineScope(Dispatchers.IO).async { work() }
    waitUntil(15_000) { waitForIdle(); result.isCompleted }
    return result.getCompleted()
}
