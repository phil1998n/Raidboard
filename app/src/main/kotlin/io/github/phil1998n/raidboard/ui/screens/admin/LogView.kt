// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.admin

import android.content.ActivityNotFoundException
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts.CreateDocument
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.ssh.LogEntry
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.setup.InputField
import io.github.phil1998n.raidboard.ui.state.TerminalState
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.launch

/** Das Log eines Containers als Liste statt als Terminal: durchsuchbar, filterbar und zum Kopieren. Neue Zeilen kommen unten dazu. */
@Composable
internal fun LogView(title: String, state: TerminalState.Log, actions: TerminalActions, modifier: Modifier = Modifier) {
    var query by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(false) }
    var problemsOnly by rememberSaveable { mutableStateOf(false) }
    val wanted = if (searching) query.trim() else ""
    val shown = remember(state.entries, wanted, problemsOnly) {
        if (wanted.isEmpty() && !problemsOnly) state.entries
        else state.entries.filter { (!problemsOnly || it.level != LogEntry.Level.NORMAL) && it.text.contains(wanted, ignoreCase = true) }
    }
    val saveFile = rememberLauncherForActivityResult(CreateDocument("text/plain")) { file -> file?.let(actions.onSaveLog) }
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    // Wer nach oben schiebt, will lesen. Erst am Ende der Liste laufen neue Zeilen wieder mit.
    var following by remember { mutableStateOf(true) }
    val dragged by list.interactionSource.collectIsDraggedAsState()
    LaunchedEffect(dragged) { if (dragged) following = false }
    LaunchedEffect(dragged, list.isScrollInProgress) { if (!dragged && !list.isScrollInProgress && !list.canScrollForward) following = true }
    LaunchedEffect(shown.lastOrNull()?.number, wanted, problemsOnly) { if (following && shown.isNotEmpty()) list.scrollToItem(shown.lastIndex) }

    GutterBox(modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        Column(Modifier.fillMaxSize().padding(top = 16.dp), Arrangement.spacedBy(12.dp)) {
            SubpageHeader(title, actions.onBack, Modifier.gutter()) {
                RoundButton(
                    if (searching) R.drawable.ic_x else R.drawable.ic_magnifying_glass,
                    stringResource(if (searching) R.string.log_search_end else R.string.log_search), { searching = !searching; following = true },
                )
                if (state.saving) Box(Modifier.size(52.dp), Alignment.Center) { CircularProgressIndicator(Modifier.size(24.dp), Orange, 3.dp, Raid.colors.soft) }
                else RoundButton(R.drawable.ic_download_simple, stringResource(R.string.log_save), {
                    try {
                        saveFile.launch("$title-${LocalDate.now()}.log")
                    } catch (_: ActivityNotFoundException) {
                        // Ohne Dateiauswahl auf dem Gerät gibt es keinen Ort zum Speichern.
                    }
                }, enabled = state.entries.isNotEmpty())
            }
            if (searching) Box(Modifier.gutter()) { InputField(query, { query = it.take(200) }, stringResource(R.string.log_search), KeyboardType.Text, {}) }
            Tabs(
                listOf(stringResource(R.string.log_all), stringResource(R.string.log_problems)), if (problemsOnly) 1 else 0,
                { problemsOnly = it == 1; following = true }, Modifier.gutter(),
            )
            if (state.keyNotInstalled) Muted(stringResource(R.string.ssh_key_failed), Modifier.gutter(), Raid.colors.warning)
            Row(Modifier.fillMaxWidth().gutter(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                val count = pluralStringResource(R.plurals.log_lines, shown.size, shown.size)
                Muted(if (state.ended) count + ", " + stringResource(R.string.log_ended) else count, Modifier.weight(1f))
                if (state.ended) SoftButton(stringResource(R.string.terminal_reconnect), actions.onConnect, icon = R.drawable.ic_arrow_clockwise)
            }
            Box(Modifier.weight(1f).fillMaxWidth()) {
                if (shown.isEmpty()) Muted(
                    stringResource(
                        when {
                            state.entries.isNotEmpty() -> R.string.log_no_match
                            state.ended -> R.string.log_no_lines
                            else -> R.string.log_waiting
                        },
                    ),
                    Modifier.gutter(),
                )
                SelectionContainer {
                    LazyColumn(Modifier.fillMaxSize(), list, PaddingValues(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        items(shown, key = { it.number }) { LogRow(it, wanted) }
                    }
                }
                if (!following && shown.isNotEmpty()) RoundButton(
                    R.drawable.ic_caret_down, stringResource(R.string.log_newest),
                    { following = true; scope.launch { list.scrollToItem(shown.lastIndex) } },
                    Modifier.align(Alignment.BottomEnd).gutter().padding(bottom = 16.dp), Orange, Ink,
                )
            }
        }
    }
}

@Composable
private fun LogRow(entry: LogEntry, wanted: String) {
    val locale = currentLocale()
    val muted = Raid.colors.muted
    val text: AnnotatedString = remember(entry, wanted, locale, muted) {
        buildAnnotatedString {
            entry.at?.atZone(ZoneId.systemDefault())?.let { at ->
                val form = if (at.toLocalDate() == LocalDate.now()) DateTimeFormatter.ofLocalizedTime(FormatStyle.MEDIUM)
                else DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT, FormatStyle.MEDIUM)
                withStyle(SpanStyle(muted)) { append(form.withLocale(locale).format(at) + "  ") }
            }
            val start = length
            append(entry.text)
            var found = if (wanted.isEmpty()) -1 else entry.text.indexOf(wanted, ignoreCase = true)
            while (found >= 0) {
                addStyle(SpanStyle(Ink, background = Orange), start + found, start + found + wanted.length)
                found = entry.text.indexOf(wanted, found + wanted.length, ignoreCase = true)
            }
        }
    }
    Text(
        text, Modifier.fillMaxWidth().gutter(), fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall,
        color = when (entry.level) {
            LogEntry.Level.ERROR -> Raid.colors.bad
            LogEntry.Level.WARNING -> Raid.colors.warning
            LogEntry.Level.NORMAL -> Raid.colors.text
        },
    )
}
