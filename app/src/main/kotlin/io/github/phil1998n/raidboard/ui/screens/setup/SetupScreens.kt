package io.github.phil1998n.raidboard.ui.screens.setup

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.components.CertificateDetails
import io.github.phil1998n.raidboard.ui.components.text
import io.github.phil1998n.raidboard.ui.state.AddServerUiState
import io.github.phil1998n.raidboard.ui.state.AddServerUiState.Step

@Composable
fun WelcomeScreen(onAdd: () -> Unit, onDemo: () -> Unit, modifier: Modifier = Modifier) = SetupColumn(modifier) {
    Text(stringResource(R.string.welcome_title), style = MaterialTheme.typography.headlineMedium)
    Text(stringResource(R.string.welcome_text))
    Button(onAdd, Modifier.fillMaxWidth()) { Text(stringResource(R.string.welcome_add)) }
    OutlinedButton(onDemo, Modifier.fillMaxWidth()) { Text(stringResource(R.string.welcome_demo)) }
    Text(stringResource(R.string.disclaimer), style = MaterialTheme.typography.bodySmall)
}

class AddServerActions(
    val onAddress: (String) -> Unit,
    val onCheckAddress: () -> Unit,
    val onTrustCertificate: () -> Unit,
    val onFollowRedirect: () -> Unit,
    val onAcceptUnencrypted: () -> Unit,
    val onAllowControl: (Boolean) -> Unit,
    val onOpenBrowser: () -> Unit,
    val onCancelBrowser: () -> Unit,
    val onSubmitKey: (String) -> Unit,
    val onBack: () -> Unit,
)

@Composable
fun AddServerScreen(state: AddServerUiState, actions: AddServerActions, modifier: Modifier = Modifier) = SetupColumn(modifier) {
    when (val step = state.step) {
        Step.Address -> AddressStep(state, actions)
        is Step.Certificate -> {
            Text(stringResource(R.string.cert_title), style = MaterialTheme.typography.headlineSmall)
            Text(stringResource(R.string.cert_text))
            CertificateDetails(step.url, step.certificate)
            Button(actions.onTrustCertificate, enabled = !state.busy) { Text(stringResource(R.string.cert_trust)) }
            TextButton(actions.onBack) { Text(stringResource(R.string.cancel)) }
        }
        is Step.Redirect -> {
            Text(stringResource(R.string.redirect_title), style = MaterialTheme.typography.headlineSmall)
            Text(stringResource(R.string.redirect_text, step.from, step.to))
            Button(actions.onFollowRedirect, enabled = !state.busy) { Text(stringResource(R.string.redirect_use)) }
            TextButton(actions.onBack) { Text(stringResource(R.string.cancel)) }
        }
        is Step.Unencrypted -> {
            Text(stringResource(R.string.http_title), style = MaterialTheme.typography.headlineSmall)
            Text(step.address.url)
            Text(stringResource(R.string.http_text))
            Button(actions.onAcceptUnencrypted, enabled = !state.busy) { Text(stringResource(R.string.http_accept)) }
            TextButton(actions.onBack) { Text(stringResource(R.string.cancel)) }
        }
        is Step.Key -> KeyStep(state, step, actions)
    }
    if (state.busy) CircularProgressIndicator()
    state.failure?.let { Text(it.text(LocalContext.current), color = MaterialTheme.colorScheme.error) }
}

@Composable
private fun AddressStep(state: AddServerUiState, actions: AddServerActions) {
    Text(stringResource(if (state.addsRemoteAddress) R.string.add_remote_hint else R.string.add_address_hint))
    OutlinedTextField(
        state.addressInput, actions.onAddress, Modifier.fillMaxWidth(),
        label = { Text(stringResource(R.string.add_address_label)) },
        singleLine = true,
        isError = state.invalidAddress,
        supportingText = if (state.invalidAddress) ({ Text(stringResource(R.string.add_address_invalid)) }) else null,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
        keyboardActions = KeyboardActions(onGo = { actions.onCheckAddress() }),
    )
    Button(actions.onCheckAddress, enabled = !state.busy) { Text(stringResource(R.string.add_check)) }
}

@Composable
private fun KeyStep(state: AddServerUiState, step: Step.Key, actions: AddServerActions) {
    // Bewusst nur im Speicher: Ein Schlüssel gehört nicht in den gespeicherten Bildschirmzustand.
    var key by remember { mutableStateOf("") }
    var manual by remember { mutableStateOf(false) }
    Text(stringResource(R.string.key_title), style = MaterialTheme.typography.headlineSmall)
    Text(step.address.url)
    if (!step.address.isEncrypted) Text(stringResource(R.string.key_http_warning), color = MaterialTheme.colorScheme.error)
    Text(stringResource(R.string.key_text))
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.key_control))
            Text(stringResource(R.string.key_control_text), style = MaterialTheme.typography.bodySmall)
        }
        Switch(state.allowControl, actions.onAllowControl, enabled = !state.waitingForBrowser)
    }
    if (state.waitingForBrowser) {
        Text(stringResource(R.string.key_waiting))
        OutlinedButton(actions.onCancelBrowser) { Text(stringResource(R.string.cancel)) }
    } else {
        Button(actions.onOpenBrowser, enabled = !state.busy) { Text(stringResource(R.string.key_open_browser)) }
    }
    if (!manual) {
        TextButton({ manual = true }) { Text(stringResource(R.string.key_manual)) }
    } else {
        Text(stringResource(R.string.key_manual_text))
        OutlinedTextField(
            key, { key = it }, Modifier.fillMaxWidth(),
            label = { Text(stringResource(R.string.key_label)) },
            singleLine = true,
            visualTransformation = PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Go),
            keyboardActions = KeyboardActions(onGo = { actions.onSubmitKey(key) }),
        )
        Button({ actions.onSubmitKey(key) }, enabled = key.isNotBlank() && !state.busy) {
            Text(stringResource(R.string.key_save))
        }
    }
}

@Composable
private fun SetupColumn(modifier: Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).imePadding().padding(24.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
        content = content,
    )
}
