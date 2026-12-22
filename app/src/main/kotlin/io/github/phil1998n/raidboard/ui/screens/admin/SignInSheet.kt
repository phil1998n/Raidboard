// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.admin

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.failureOrNull
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.domain.WebAdmin
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.setup.InputField
import io.github.phil1998n.raidboard.ui.theme.Raid
import kotlinx.coroutines.launch

/** Anmeldung als root für alles, was der API-Schlüssel nicht kann. Sperrt Bildschirmfotos, solange sie offen ist. */
@Composable
fun SignInSheet(serverName: String, web: WebAdmin, protectScreen: (Boolean) -> Unit, onSignedIn: () -> Unit, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    // Bewusst nur im Speicher: Das Passwort gehört nicht in den gespeicherten Bildschirmzustand.
    // Wechselt unter dem Blatt der Server, beginnt es von vorn und nimmt das getippte Passwort nicht mit.
    var password by remember(web) { mutableStateOf("") }
    var remember by remember(web) { mutableStateOf(false) }
    var busy by remember(web) { mutableStateOf(false) }
    var address by remember(web) { mutableStateOf<ServerAddress?>(null) }
    var failure by remember(web) { mutableStateOf<ApiFailure?>(null) }

    DisposableEffect(Unit) {
        protectScreen(true)
        onDispose { protectScreen(false) }
    }
    // Nach einem Fehler neu gelesen: Die Verbindung kann inzwischen über eine andere Adresse laufen.
    LaunchedEffect(web, failure) {
        attempt { web.address() }.onSuccess { address = it }.failureOrNull()?.let { if (failure == null) failure = it }
    }
    FloatingSheet(onDismiss) { close ->
        SheetTitle(stringResource(R.string.sign_in_title), stringResource(R.string.sign_in_text))
        val target = address
        val unencrypted = target != null && !target.isEncrypted
        IconRow(
            serverName, if (unencrypted) stringResource(R.string.sign_in_unencrypted) else target?.url?.substringAfter("://"),
            textColor = if (unencrypted) Raid.colors.bad else Raid.colors.muted,
            leading = { IconDisc(if (unencrypted) R.drawable.ic_warning else R.drawable.ic_lock) },
        )
        val submit = {
            if (target != null && password.isNotEmpty() && !busy) {
                busy = true
                failure = null
                scope.launch {
                    val result = attempt { web.signIn(password, remember, allowUnencrypted = target.takeIf { unencrypted }) }
                    busy = false
                    failure = result.failureOrNull()
                    if (result.isSuccess) close(onSignedIn) else password = ""
                }
            }
        }
        InputField(password, { password = it }, stringResource(R.string.root_password), KeyboardType.Password, submit, secret = true, container = Raid.colors.soft)
        if (target?.isEncrypted == true) {
            SwitchRow(stringResource(R.string.remember_password), stringResource(R.string.remember_password_text), remember, !busy, { remember = it })
        }
        failure?.let {
            Text(
                it.text(LocalContext.current), Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                color = Raid.colors.bad, style = MaterialTheme.typography.bodyMedium,
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            PillButton(
                stringResource(if (unencrypted) R.string.sign_in_anyway else R.string.sign_in), submit, icon = R.drawable.ic_key,
                enabled = target != null && password.isNotEmpty(), busy = busy, colors = if (unencrypted) Pills.danger else Pills.main,
            )
            QuietButton(stringResource(R.string.cancel), { close(onDismiss) })
        }
    }
}
