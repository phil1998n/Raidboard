package io.github.phil1998n.raidboard.ui.components

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Area
import io.github.phil1998n.raidboard.ui.state.Access

@Composable
fun InfoCard(title: String?, modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Card(modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (title != null) Text(title, style = MaterialTheme.typography.titleMedium)
            content()
        }
    }
}

@Composable
fun LabeledValue(label: String, value: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(label, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value)
    }
}

/** Zeigt genau einen der Zustände: lädt, Fehler ohne Daten, veraltete Daten mit Hinweis, aktuelle Daten. */
@Composable
fun <T> SectionContent(
    section: Section<T>,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit = {},
    content: @Composable (T) -> Unit,
) {
    val data = section.data
    val failure = section.failure
    if (section.isLoading) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            Text(stringResource(R.string.loading))
        }
    }
    if (failure != null) FailureNote(failure, section, onRetry, onCheckCertificate)
    if (data != null) content(data)
}

@Composable
private fun FailureNote(
    failure: ApiFailure,
    section: Section<*>,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
) {
    Column {
        Text(failure.text(LocalContext.current), color = MaterialTheme.colorScheme.error)
        if (section.isStale) Text(stringResource(R.string.stale_since, timeText(section.updatedAt)))
        Row {
            TextButton(onRetry) { Text(stringResource(R.string.retry)) }
            if (failure is ApiFailure.CertificateUntrusted || failure is ApiFailure.CertificateChanged) {
                TextButton({ onCheckCertificate(failure) }) { Text(stringResource(R.string.check_certificate)) }
            }
        }
    }
}

/** Erklärt, warum in einem Bereich keine Schaltflächen zu sehen sind. */
@Composable
fun AccessHint(access: Access, area: Area) {
    val text = when (access.hint(area)) {
        Access.Hint.VIEW_ONLY -> R.string.hint_view_only
        Access.Hint.NO_PERMISSION -> R.string.hint_no_permission
        Access.Hint.PERMISSIONS_UNKNOWN -> R.string.hint_permissions_unknown
        null -> return
    }
    Text(stringResource(text), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
fun EmptyNote(text: String = stringResource(R.string.empty_generic)) {
    Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant)
}
