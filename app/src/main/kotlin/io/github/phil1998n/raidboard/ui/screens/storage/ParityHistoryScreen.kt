// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.storage

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.ParityRun
import io.github.phil1998n.raidboard.domain.ParityStatus
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.ParityUiState
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.util.concurrent.TimeUnit

@Composable
fun ParityHistoryScreen(state: ParityUiState, onBack: () -> Unit, onRetry: () -> Unit, onCheckCertificate: (ApiFailure) -> Unit) = ScreenList {
    block("header") { SubpageHeader(stringResource(R.string.parity_history), onBack) }
    state.current?.takeIf { it.isActive }?.let { block("current") { ParityCard(it) } }
    val runs = state.history.data
    if (runs == null || state.history.failure != null || state.history.outdated) block("section") { SectionContent(state.history, onRetry, onCheckCertificate) {} }
    if (runs != null && runs.isEmpty()) block("empty") { MessageCard(R.drawable.ic_shield_check, null, stringResource(R.string.parity_no_history)) }
    // Nur abgeschlossene Prüfungen lassen sich vergleichen, abgebrochene sind immer kürzer.
    val longest = runs.orEmpty().filter { it.phase == ParityStatus.Phase.COMPLETED }.maxOfOrNull { it.seconds ?: 0 } ?: 0
    runs.orEmpty().forEachIndexed { index, run -> block(index) { RunCard(run, longest) } }
}

@Composable
private fun RunCard(run: ParityRun, longest: Long) = RaidCard {
    val completed = run.phase == ParityStatus.Phase.COMPLETED
    val errors = run.errors ?: 0
    val result = when (run.phase) {
        ParityStatus.Phase.COMPLETED -> stringResource(R.string.parity_done)
        ParityStatus.Phase.CANCELLED -> stringResource(R.string.parity_was_cancelled)
        else -> stringResource(R.string.parity_was_failed)
    }
    IconRow(
        dateText(run.date),
        listOfNotNull(
            result,
            run.seconds?.let { stringResource(R.string.hours_minutes, TimeUnit.SECONDS.toHours(it), TimeUnit.SECONDS.toMinutes(it) % 60) },
            run.bytesPerSecond?.let { stringResource(R.string.per_second, bytesText(it)) },
        ).joinToString(", "),
        leading = {
            val bad = errors > 0 || run.phase == ParityStatus.Phase.FAILED
            IconDisc(
                if (bad) R.drawable.ic_warning else if (completed) R.drawable.ic_check else R.drawable.ic_x,
                content = if (bad) Raid.colors.bad else if (completed) Raid.colors.good else Raid.colors.muted,
            )
        },
    )
    val seconds = run.seconds
    if (completed && seconds != null && longest > 0) Bar(seconds.toFloat() / longest, stringResource(R.string.parity_duration_bar))
    if (errors > 0) Text(pluralStringResource(R.plurals.problems, errors, errors), color = Raid.colors.bad, style = MaterialTheme.typography.titleSmall)
}
