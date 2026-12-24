// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Area
import io.github.phil1998n.raidboard.ui.state.Access
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.time.Instant

/** Zeigt genau einen der Zustände: lädt, Fehler ohne Daten, veraltete Daten mit Hinweis, alte Daten beim Aktualisieren, aktuelle Daten. */
@Composable
fun <T> SectionContent(
    section: Section<T>,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit = {},
    /** `false`, wenn schon der Kopf der Seite sagt, dass sie aktualisiert. */
    showUpdating: Boolean = true,
    content: @Composable (T) -> Unit,
) {
    val data = section.data
    val failure = section.failure
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        when {
            data == null && failure != null -> FailureCard(failure, onRetry, onCheckCertificate)
            data == null -> LoadingCard()
            failure != null -> StaleNote(failure, section, onRetry, onCheckCertificate)
            showUpdating -> section.updatingSince?.let { UpdatingNote(it) }
        }
        if (data != null) content(data)
    }
}

/** Kleiner Hinweis, solange noch die Werte von früher zu sehen sind. */
@Composable
fun UpdatingNote(since: Instant, modifier: Modifier = Modifier) = Row(modifier, Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
    CircularProgressIndicator(Modifier.size(14.dp), Orange, 2.dp, Raid.colors.track)
    Text(stringResource(R.string.updating_since, seenText(since)), color = Raid.colors.muted, style = MaterialTheme.typography.bodyLarge)
}

@Composable
fun LoadingCard(text: String = stringResource(R.string.loading)) = RaidCard(Modifier.fillMaxWidth()) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        CircularProgressIndicator(Modifier.size(24.dp), Orange, 3.dp, Raid.colors.soft)
        Text(text, style = MaterialTheme.typography.bodyLarge)
    }
}

@DrawableRes
private fun ApiFailure.icon(): Int = when (this) {
    is ApiFailure.Unreachable, is ApiFailure.Timeout -> R.drawable.ic_wifi_slash
    is ApiFailure.KeyRejected, is ApiFailure.KeyUnreadable, is ApiFailure.MissingPermission -> R.drawable.ic_key
    is ApiFailure.CertificateUntrusted, is ApiFailure.CertificateChanged, is ApiFailure.TlsFailed -> R.drawable.ic_lock
    else -> R.drawable.ic_warning
}

private val ApiFailure.isCertificate get() = this is ApiFailure.CertificateUntrusted || this is ApiFailure.CertificateChanged

@Composable
private fun FailureCard(failure: ApiFailure, onRetry: () -> Unit, onCheckCertificate: (ApiFailure) -> Unit) =
    MessageCard(failure.icon(), stringResource(R.string.no_connection).takeIf { failure is ApiFailure.Unreachable || failure is ApiFailure.Timeout }, failure.text(LocalContext.current), Orange, Ink) {
        if (failure.isCertificate) {
            PillButton(stringResource(R.string.check_certificate), { onCheckCertificate(failure) }, icon = R.drawable.ic_shield_check)
            QuietButton(stringResource(R.string.retry), onRetry)
        } else {
            PillButton(stringResource(R.string.retry), onRetry, icon = R.drawable.ic_arrow_clockwise)
        }
    }

/** Mittig gesetzte Nachricht für leere und fehlgeschlagene Bereiche. */
@Composable
fun MessageCard(
    @DrawableRes icon: Int,
    title: String?,
    text: String,
    discColor: Color = Raid.colors.soft,
    iconColor: Color = Raid.colors.text,
    actions: (@Composable ColumnScope.() -> Unit)? = null,
) = RaidCard(Modifier.fillMaxWidth(), padding = 24.dp, gap = 20.dp) {
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
        IconDisc(icon, Modifier.padding(bottom = 8.dp), discColor, iconColor, 72.dp)
        if (title != null) Text(title, style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
        Text(text, color = if (title == null) Raid.colors.text else Raid.colors.muted, style = MaterialTheme.typography.bodyLarge, textAlign = TextAlign.Center)
    }
    if (actions != null) Column(verticalArrangement = Arrangement.spacedBy(4.dp), content = actions)
}

/** Die Daten darunter sind alt. Das muss vor den Daten stehen. */
@Composable
private fun StaleNote(failure: ApiFailure, section: Section<*>, onRetry: () -> Unit, onCheckCertificate: (ApiFailure) -> Unit) = Row(
    Modifier.fillMaxWidth().background(Orange, RoundedCornerShape(28.dp)).padding(start = 18.dp, top = 12.dp, end = 12.dp, bottom = 12.dp),
    Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
) {
    RaidIcon(failure.icon(), tint = Ink)
    Column(Modifier.weight(1f)) {
        Text(stringResource(R.string.stale_since, seenText(section.updatedAt)), color = Ink, style = MaterialTheme.typography.titleSmall)
        Text(failure.text(LocalContext.current), color = Ink, style = MaterialTheme.typography.bodySmall)
    }
    if (failure.isCertificate) {
        RoundButton(R.drawable.ic_shield_check, stringResource(R.string.check_certificate), { onCheckCertificate(failure) }, container = Ink, content = Color.White, size = 48.dp)
    } else {
        RoundButton(R.drawable.ic_arrow_clockwise, stringResource(R.string.retry), onRetry, container = Ink, content = Color.White, size = 48.dp)
    }
}

/** Erklärt, warum in einem Bereich keine Schaltflächen zu sehen sind. */
@Composable
fun AccessHint(access: Access, area: Area, modifier: Modifier = Modifier) {
    val text = when (access.hint(area)) {
        Access.Hint.VIEW_ONLY -> R.string.hint_view_only
        Access.Hint.NO_PERMISSION -> R.string.hint_no_permission
        Access.Hint.PERMISSIONS_UNKNOWN -> R.string.hint_permissions_unknown
        null -> return
    }
    Row(modifier.fillMaxWidth().padding(horizontal = 4.dp), Arrangement.spacedBy(10.dp)) {
        RaidIcon(R.drawable.ic_eye, tint = Raid.colors.muted, size = 20.dp)
        Muted(stringResource(text))
    }
}
