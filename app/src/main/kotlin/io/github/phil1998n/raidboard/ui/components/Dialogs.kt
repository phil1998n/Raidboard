package io.github.phil1998n.raidboard.ui.components

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.CertificateInfo
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAction.ContainerAction
import io.github.phil1998n.raidboard.domain.ServerAction.VmAction
import io.github.phil1998n.raidboard.ui.state.Confirmation
import java.time.Instant

@Composable
fun ConfirmDialog(title: String, text: String?, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = text?.let { { Text(it) } },
        confirmButton = { TextButton(onConfirm) { Text(stringResource(R.string.confirm_yes)) } },
        dismissButton = { TextButton(onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

@Composable
fun ActionConfirmation(confirmation: Confirmation, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    val (title, text) = when (val action = confirmation.action) {
        ServerAction.StopArray -> return StopArrayDialog(confirmation, onConfirm, onDismiss)
        ServerAction.StartArray -> stringResource(R.string.confirm_start_array) to null
        is ServerAction.StartParityCheck -> stringResource(R.string.confirm_parity_start) to stringResource(
            if (action.correct) R.string.confirm_parity_correct_text else R.string.confirm_parity_start_text,
        )
        ServerAction.CancelParityCheck -> stringResource(R.string.confirm_parity_cancel) to null
        is ContainerAction -> when (action.kind) {
            ContainerAction.Kind.RESTART -> stringResource(R.string.confirm_restart, action.name) to null
            ContainerAction.Kind.UPDATE ->
                stringResource(R.string.confirm_update, action.name) to stringResource(R.string.confirm_update_text)
            else -> stringResource(R.string.confirm_stop, action.name) to null
        }
        ServerAction.UpdateAllContainers ->
            stringResource(R.string.confirm_update_all) to stringResource(R.string.confirm_update_all_text)
        is VmAction -> when (action.kind) {
            VmAction.Kind.REBOOT -> stringResource(R.string.confirm_restart, action.name) to null
            VmAction.Kind.FORCE_STOP ->
                stringResource(R.string.confirm_force_stop, action.name) to stringResource(R.string.confirm_force_stop_text)
            else -> stringResource(R.string.confirm_stop, action.name) to null
        }
        ServerAction.ArchiveAllNotifications -> stringResource(R.string.confirm_archive_all) to null
        else -> stringResource(R.string.confirm_yes) to null
    }
    ConfirmDialog(title, text, onConfirm, onDismiss)
}

@Composable
private fun StopArrayDialog(confirmation: Confirmation, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    val unknown = stringResource(R.string.unknown)
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.confirm_stop_array)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(R.string.confirm_stop_array_text))
                if (confirmation.checking) {
                    Text(stringResource(R.string.confirm_checking))
                } else {
                    Text(stringResource(R.string.confirm_containers, confirmation.runningContainers?.toString() ?: unknown))
                    Text(stringResource(R.string.confirm_vms, confirmation.runningVms?.toString() ?: unknown))
                    val parity = when (confirmation.parityActive) {
                        true -> stringResource(R.string.yes)
                        false -> stringResource(R.string.no)
                        null -> unknown
                    }
                    Text(stringResource(R.string.confirm_parity, parity))
                }
            }
        },
        confirmButton = {
            TextButton(onConfirm, enabled = !confirmation.checking) { Text(stringResource(R.string.array_stop)) }
        },
        dismissButton = { TextButton(onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

@Composable
fun CertificateDetails(address: String, certificate: CertificateInfo) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(stringResource(R.string.cert_address, address))
        Text(stringResource(R.string.cert_subject, certificate.subject))
        Text(stringResource(R.string.cert_issuer, certificate.issuer))
        Text(stringResource(R.string.cert_valid_until, dateTimeText(Instant.ofEpochMilli(certificate.validUntilEpochMillis))))
        Text(stringResource(R.string.cert_fingerprint))
        Text(certificate.sha256)
    }
}
