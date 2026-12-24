// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.CertificateInfo
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAction.ContainerAction
import io.github.phil1998n.raidboard.domain.ServerAction.VmAction
import io.github.phil1998n.raidboard.ui.screens.setup.InputField
import io.github.phil1998n.raidboard.ui.state.Confirmation
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.time.Instant

/** Rückfrage als Blatt. Der Knopf nennt die Aktion statt nur „Ja“. */
@Composable
fun ConfirmSheet(
    title: String,
    text: String?,
    button: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    @DrawableRes icon: Int = R.drawable.ic_check,
    danger: Boolean = false,
    /** Nennt das Ziel, damit bei mehreren Servern nichts auf dem falschen landet. */
    serverName: String? = null,
    enabled: Boolean = true,
) = FloatingSheet(onDismiss) { close ->
    SheetTitle(title, text)
    if (serverName != null) IconRow(serverName, null, leading = { IconDisc(R.drawable.ic_hard_drives) })
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        PillButton(button, { close(onConfirm) }, icon = icon, colors = if (danger) Pills.danger else Pills.main, enabled = enabled)
        QuietButton(stringResource(R.string.cancel), { close(onDismiss) })
    }
}

@Composable
fun ActionConfirmation(
    confirmation: Confirmation, serverName: String, onStart: (arrayPassword: String?) -> Unit, onDismiss: () -> Unit, protectScreen: (Boolean) -> Unit,
) {
    val onConfirm = { onStart(null) }
    @Composable
    fun ask(title: String, text: Int?, button: Int, icon: Int, danger: Boolean = false) =
        ConfirmSheet(title, text?.let { stringResource(it) }, stringResource(button), onConfirm, onDismiss, icon, danger, serverName, enabled = !confirmation.checking)

    when (val action = confirmation.action) {
        ServerAction.StopArray -> SlideSheet(
            R.string.confirm_stop_array, R.string.stop_array_shares, R.string.slide_to_stop, confirmation, serverName, onConfirm, onDismiss,
        )
        ServerAction.RestartServer -> SlideSheet(
            R.string.confirm_server_restart, R.string.server_restart_text, R.string.slide_to_restart, confirmation, serverName, onConfirm, onDismiss,
        )
        ServerAction.ShutDownServer -> SlideSheet(
            R.string.confirm_server_shut_down, R.string.server_shut_down_text, R.string.slide_to_shut_down, confirmation, serverName, onConfirm, onDismiss,
        )
        is ServerAction.StartArray -> StartArraySheet(confirmation, serverName, onStart, onDismiss, protectScreen)
        is ServerAction.ContainerBatch -> {
            val count = action.containers.size
            val (title, button, icon) = when (action.kind) {
                ContainerAction.Kind.RESTART -> Triple(R.plurals.confirm_batch_restart, R.string.restart, R.drawable.ic_arrow_clockwise)
                ContainerAction.Kind.UPDATE -> Triple(R.plurals.confirm_batch_update, R.string.update, R.drawable.ic_download_simple)
                else -> Triple(R.plurals.confirm_batch_stop, R.string.stop, R.drawable.ic_stop)
            }
            ConfirmSheet(
                pluralStringResource(title, count, count), action.containers.joinToString(", ") { it.name }, stringResource(button),
                onConfirm, onDismiss, icon, serverName = serverName, enabled = !confirmation.checking,
            )
        }
        is ServerAction.StartParityCheck -> ask(
            stringResource(R.string.confirm_parity_start),
            if (action.correct) R.string.confirm_parity_correct_text else R.string.confirm_parity_start_text,
            if (action.correct) R.string.parity_start_correct else R.string.parity_start, R.drawable.ic_shield_check,
        )
        ServerAction.CancelParityCheck ->
            ask(stringResource(R.string.confirm_parity_cancel), null, R.string.parity_cancel, R.drawable.ic_x, danger = true)
        is ContainerAction -> when (action.kind) {
            ContainerAction.Kind.RESTART ->
                ask(stringResource(R.string.confirm_restart, action.name), null, R.string.restart, R.drawable.ic_arrow_clockwise)
            ContainerAction.Kind.UPDATE -> ask(
                stringResource(R.string.confirm_update, action.name), R.string.confirm_update_text, R.string.update,
                R.drawable.ic_download_simple,
            )
            else -> ask(stringResource(R.string.confirm_stop, action.name), null, R.string.stop, R.drawable.ic_stop)
        }
        ServerAction.UpdateAllContainers -> ask(
            stringResource(R.string.confirm_update_all), R.string.confirm_update_all_text, R.string.update_all,
            R.drawable.ic_download_simple,
        )
        is VmAction -> when (action.kind) {
            VmAction.Kind.REBOOT ->
                ask(stringResource(R.string.confirm_restart, action.name), null, R.string.restart, R.drawable.ic_arrow_clockwise)
            VmAction.Kind.FORCE_STOP -> ask(
                stringResource(R.string.confirm_force_stop, action.name), R.string.confirm_force_stop_text, R.string.force_stop,
                R.drawable.ic_lightning, danger = true,
            )
            else -> ask(stringResource(R.string.confirm_vm_stop, action.name), null, R.string.shut_down, R.drawable.ic_power)
        }
        ServerAction.StartMover -> ask(stringResource(R.string.confirm_mover), R.string.confirm_mover_text, R.string.mover_start, R.drawable.ic_play)
        ServerAction.ArchiveAllNotifications ->
            ask(stringResource(R.string.confirm_archive_all), null, R.string.archive_all, R.drawable.ic_archive)
        else -> ask(stringResource(R.string.confirm_yes), null, R.string.confirm_yes, R.drawable.ic_check)
    }
}

/** Unraid nimmt in der API nur druckbares ASCII an. */
private fun String.isUsable() = all { it in ' '..'~' }

/** Fragt nach dem Passwort, wenn das Array verschlüsselte Platten hat. Es bleibt nur in diesem Blatt und geht nie in den gespeicherten Bildschirmzustand. */
@Composable
private fun StartArraySheet(
    confirmation: Confirmation, serverName: String, onStart: (String?) -> Unit, onDismiss: () -> Unit, protectScreen: (Boolean) -> Unit,
) {
    var password by remember(confirmation.serverId) { mutableStateOf("") }
    val encrypted = confirmation.encryptedDisks
    // Schon bevor feststeht, ob ein Passwort nötig ist: Ein offenes Blatt übernimmt den Schutz nachträglich nicht mehr.
    ProtectScreen(protectScreen)
    FloatingSheet(onDismiss) { close ->
        SheetTitle(
            stringResource(R.string.confirm_start_array),
            when {
                confirmation.checking -> stringResource(R.string.array_start_checking)
                encrypted -> stringResource(R.string.array_encrypted_text)
                else -> null
            },
        )
        val open = encrypted && confirmation.unencryptedConnection
        IconRow(
            serverName, if (open) stringResource(R.string.array_password_unencrypted) else null,
            textColor = if (open) Raid.colors.bad else Raid.colors.muted,
            leading = { IconDisc(if (open) R.drawable.ic_warning else R.drawable.ic_hard_drives) },
        )
        val start = { if (password.isUsable()) close { onStart(password.ifEmpty { null }) } }
        if (encrypted) InputField(
            password, { password = it }, stringResource(R.string.array_password), KeyboardType.Password, start,
            error = if (password.isUsable()) null else stringResource(R.string.array_password_ascii), secret = true, container = Raid.colors.soft,
        )
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            val risky = open && password.isNotEmpty()
            PillButton(
                stringResource(if (risky) R.string.array_start_unencrypted else R.string.array_start), start, icon = R.drawable.ic_play,
                enabled = password.isUsable(), busy = confirmation.checking, colors = if (risky) Pills.danger else Pills.main,
            )
            QuietButton(stringResource(R.string.cancel), { close(onDismiss) })
        }
    }
}

/** Für alles, was sämtliche Dienste beendet. Ausgelöst wird nur durch Schieben. */
@Composable
private fun SlideSheet(
    title: Int, text: Int, slide: Int, confirmation: Confirmation, serverName: String, onConfirm: () -> Unit, onDismiss: () -> Unit,
) =
    FloatingSheet(onDismiss) { close ->
        SheetTitle(stringResource(title), stringResource(text, serverName))
        if (confirmation.checking) {
            Text(stringResource(R.string.confirm_checking), style = MaterialTheme.typography.bodyLarge)
        } else {
            Ending(confirmation)
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            SlideToConfirm(stringResource(slide), enabled = !confirmation.checking, onConfirm = { close(onConfirm) })
            QuietButton(stringResource(R.string.cancel), { close(onDismiss) })
        }
    }

/** Was dadurch endet. Unbekanntes wird genannt, statt wie „nichts“ auszusehen. */
@Composable
private fun Ending(confirmation: Confirmation) = Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
    val containers = confirmation.runningContainers
    val vms = confirmation.runningVms
    val unknown = stringResource(R.string.stop_unknown)
    if (containers != 0) IconRow(
        containers?.let { pluralStringResource(R.plurals.running_containers, it, it) } ?: stringResource(R.string.nav_docker),
        containers?.let { pluralStringResource(R.plurals.stop_containers_text, it) } ?: unknown,
        leading = { IconDisc(R.drawable.ic_cube) },
    )
    if (vms != 0) IconRow(
        vms?.let { pluralStringResource(R.plurals.running_vms, it, it) } ?: stringResource(R.string.nav_vms),
        vms?.let { pluralStringResource(R.plurals.stop_vms_text, it) } ?: unknown,
        leading = { IconDisc(R.drawable.ic_desktop) },
    )
    if (confirmation.parityActive != false) IconRow(
        stringResource(R.string.parity_check),
        if (confirmation.parityActive == null) unknown else stringResource(R.string.stop_parity_text),
        leading = { IconDisc(R.drawable.ic_hard_drives) },
    )
    if (containers == 0 && vms == 0 && confirmation.parityActive == false) {
        Text(stringResource(R.string.stop_nothing), style = MaterialTheme.typography.bodyLarge)
    }
}

@Composable
fun CertificateDetails(address: String, certificate: CertificateInfo, modifier: Modifier = Modifier) =
    Column(modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp)) {
        Detail(R.string.cert_address_label, address)
        Detail(R.string.cert_subject_label, certificate.subject)
        Detail(R.string.cert_issuer_label, certificate.issuer)
        Detail(R.string.cert_valid_label, dateTimeText(Instant.ofEpochMilli(certificate.validUntilEpochMillis)))
        Column {
            Muted(stringResource(R.string.cert_fingerprint))
            Text(certificate.sha256.readableFingerprint(), fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
        }
    }

/** Vierergruppen lassen sich leichter vergleichen als 64 Zeichen am Stück. */
private fun String.readableFingerprint(): String = filter(Char::isLetterOrDigit).uppercase().chunked(4).joinToString(" ")

@Composable
fun Detail(label: Int, value: String) = Column {
    Muted(stringResource(label))
    Text(value, style = MaterialTheme.typography.titleSmall, color = Raid.colors.text)
}
