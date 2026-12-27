// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.setup

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.net.FoundServer
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.AddServerUiState
import io.github.phil1998n.raidboard.ui.state.AddServerUiState.Step
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid

private val Night = Color(0xFF120A07)

/** Bildschirmfüllendes Bild mit Text und Knöpfen am unteren Rand. Immer dunkel, unabhängig vom Thema. */
@Composable
fun NightPage(title: String, text: String, modifier: Modifier = Modifier, actions: @Composable ColumnScope.() -> Unit) = BoxWithConstraints(
    modifier.fillMaxSize().background(Night),
) {
    StatusBarIcons(dark = true)
    // Im Querformat steht das Bild neben dem Text statt darüber.
    val wide = maxWidth > maxHeight
    val imageHeight = maxHeight * .62f
    Image(
        painterResource(R.drawable.hero_welcome), null,
        if (wide) Modifier.fillMaxHeight().fillMaxWidth(.45f) else Modifier.fillMaxWidth().height(imageHeight),
        contentScale = ContentScale.Crop, alignment = if (wide) Alignment.Center else Alignment.TopCenter,
    )
    if (!wide) Box(
        Modifier.padding(top = imageHeight * .5f).fillMaxSize()
            .background(Brush.verticalGradient(0f to Night.copy(alpha = 0f), .38f to Night, 1f to Night)),
    )
    Column(
        Modifier.align(if (wide) Alignment.CenterEnd else Alignment.BottomCenter)
            .then(if (wide) Modifier.fillMaxWidth(.55f) else Modifier.widthIn(max = 480.dp)).verticalScroll(rememberScrollState())
            .windowInsetsPadding(WindowInsets.safeDrawing).padding(24.dp),
        Arrangement.spacedBy(14.dp),
    ) {
        Text(title, Modifier.semantics { heading() }, color = Color.White, style = MaterialTheme.typography.displaySmall)
        Text(text, Modifier.padding(bottom = 10.dp), color = Color(0xFFE3D3CA), style = MaterialTheme.typography.bodyLarge)
        actions()
    }
}

@Composable
fun WelcomeScreen(onAdd: () -> Unit, onDemo: () -> Unit, modifier: Modifier = Modifier) =
    NightPage(stringResource(R.string.welcome_title), stringResource(R.string.welcome_text), modifier) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            PillButton(stringResource(R.string.welcome_connect), onAdd, colors = Pills.orange)
            QuietButton(stringResource(R.string.welcome_demo), onDemo, color = Color.White)
        }
        Text(
            stringResource(R.string.welcome_disclaimer), Modifier.fillMaxWidth(), color = Color(0xFFC2B1A7),
            style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center,
        )
    }

class AddServerActions(
    val onAddress: (String) -> Unit,
    val onCheckAddress: () -> Unit,
    val onFound: (FoundServer) -> Unit = {},
    val onTrustCertificate: () -> Unit,
    val onFollowRedirect: () -> Unit,
    val onAcceptUnencrypted: () -> Unit,
    val onAllowControl: (Boolean) -> Unit,
    val onOpenBrowser: () -> Unit,
    val onCancelBrowser: () -> Unit,
    val onSubmitKey: (String) -> Unit,
    /** Einen Schritt zurück oder, im ersten Schritt, ganz hinaus. */
    val onBack: () -> Unit,
)

@Composable
fun AddServerScreen(
    state: AddServerUiState,
    /** Server, die sich im Heimnetz melden. */
    found: List<FoundServer>,
    actions: AddServerActions,
    modifier: Modifier = Modifier,
) = GutterBox(modifier.fillMaxSize()) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).windowInsetsPadding(WindowInsets.safeDrawing).gutter()
            .padding(top = 16.dp, bottom = 24.dp),
        Arrangement.spacedBy(20.dp),
    ) {
        RoundButton(R.drawable.ic_arrow_left, stringResource(R.string.back), actions.onBack)
        when (val step = state.step) {
            Step.Address -> AddressStep(state, found, actions)
            is Step.Certificate -> {
                StepTitle(R.drawable.ic_shield_check, stringResource(R.string.cert_title), stringResource(R.string.cert_text))
                RaidCard { CertificateDetails(step.url, step.certificate) }
                FailureText(state)
                PillButton(stringResource(R.string.cert_trust), actions.onTrustCertificate, icon = R.drawable.ic_check, busy = state.busy)
            }
            is Step.Redirect -> {
                StepTitle(R.drawable.ic_link_simple, stringResource(R.string.redirect_title), stringResource(R.string.redirect_text, step.from, step.to))
                FailureText(state)
                PillButton(stringResource(R.string.redirect_use), actions.onFollowRedirect, busy = state.busy)
            }
            is Step.Unencrypted -> {
                FailureText(state)
                UnencryptedStep(step.address.url, state.busy, actions.onAcceptUnencrypted, actions.onBack)
            }
            is Step.Key -> KeyStep(state, step, actions)
        }
    }
}

/** Ausdrückliches Ja, bevor der API-Schlüssel unverschlüsselt gesendet wird. Betont ist der sichere Weg. */
@Composable
fun UnencryptedStep(url: String, busy: Boolean, onAccept: () -> Unit, onCancel: () -> Unit) {
    StepTitle(R.drawable.ic_warning, stringResource(R.string.http_title), stringResource(R.string.http_text))
    RaidCard(Modifier.fillMaxWidth()) { Detail(R.string.cert_address_label, url) }
    Text(stringResource(R.string.http_advice), color = Raid.colors.muted, style = MaterialTheme.typography.bodyMedium)
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        PillButton(stringResource(R.string.cancel), onCancel, icon = R.drawable.ic_x, enabled = !busy)
        QuietButton(stringResource(if (busy) R.string.connecting else R.string.http_accept), onAccept, color = Raid.colors.bad, enabled = !busy)
    }
}

@Composable
private fun StepTitle(icon: Int, title: String, text: String) = Column(Modifier.padding(top = 12.dp), Arrangement.spacedBy(10.dp)) {
    IconDisc(icon, Modifier.padding(bottom = 10.dp), Orange, Ink, 72.dp)
    Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineLarge)
    Text(text, color = Raid.colors.muted, style = MaterialTheme.typography.bodyLarge)
}

@Composable
private fun FailureText(state: AddServerUiState) {
    val failure = state.failure ?: return
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Raid.colors.card).padding(16.dp).semantics { liveRegion = LiveRegionMode.Polite },
        Arrangement.spacedBy(12.dp),
    ) {
        RaidIcon(R.drawable.ic_warning, tint = Raid.colors.bad)
        Text(failure.text(LocalContext.current), style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun AddressStep(state: AddServerUiState, found: List<FoundServer>, actions: AddServerActions) {
    StepTitle(
        if (state.addsRemoteAddress) R.drawable.ic_globe else R.drawable.ic_hard_drives,
        stringResource(if (state.addsRemoteAddress) R.string.add_remote_heading else R.string.add_address_title),
        stringResource(if (state.addsRemoteAddress) R.string.add_remote_hint else R.string.add_address_hint),
    )
    InputField(
        state.addressInput, actions.onAddress, stringResource(R.string.add_address_label), KeyboardType.Uri, actions.onCheckAddress,
        error = if (state.invalidAddress) stringResource(R.string.add_address_invalid) else null,
    )
    FailureText(state)
    PillButton(stringResource(if (state.busy) R.string.add_checking else R.string.add_check), actions.onCheckAddress, busy = state.busy)
    if (found.isNotEmpty()) RaidCard {
        Text(stringResource(R.string.found_servers), style = MaterialTheme.typography.titleMedium)
        found.forEach { server ->
            IconRow(
                server.name, server.address,
                Modifier.clip(RoundedCornerShape(24.dp)).clickable(enabled = !state.busy, role = Role.Button) { actions.onFound(server) },
                leading = { IconDisc(R.drawable.ic_broadcast) }, trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
            )
        }
        Muted(stringResource(R.string.found_servers_text))
    }
}

/** In einer Karte braucht das Feld mit [container] eine andere Farbe als die Karte. */
@Composable
internal fun InputField(
    value: String, onValue: (String) -> Unit, label: String, keyboard: KeyboardType, onGo: () -> Unit,
    error: String? = null, secret: Boolean = false, container: Color = Raid.colors.card,
) {
    val colors = TextFieldDefaults.colors(
        focusedContainerColor = container, unfocusedContainerColor = container, errorContainerColor = container,
        focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, errorIndicatorColor = Color.Transparent,
        focusedLabelColor = Raid.colors.muted, unfocusedLabelColor = Raid.colors.muted, cursorColor = Orange,
    )
    TextField(
        value, onValue, Modifier.fillMaxWidth(), label = { Text(label) }, singleLine = true, isError = error != null,
        supportingText = error?.let { { Text(it, style = MaterialTheme.typography.bodySmall) } },
        textStyle = MaterialTheme.typography.labelLarge, shape = RoundedCornerShape(28.dp), colors = colors,
        visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = keyboard, imeAction = ImeAction.Go),
        keyboardActions = KeyboardActions(onGo = { onGo() }),
    )
}

@Composable
private fun KeyStep(state: AddServerUiState, step: Step.Key, actions: AddServerActions) {
    // Bewusst nur im Speicher: Ein Schlüssel gehört nicht in den gespeicherten Bildschirmzustand.
    var key by remember { mutableStateOf("") }
    var manual by remember { mutableStateOf(false) }
    StepTitle(R.drawable.ic_key, stringResource(R.string.key_title), stringResource(R.string.key_text))
    RaidCard(gap = 20.dp) {
        IconRow(
            step.address.url.substringAfter("://"), if (step.address.isEncrypted) null else stringResource(R.string.key_http_warning),
            textColor = Raid.colors.bad, leading = { IconDisc(if (step.address.isEncrypted) R.drawable.ic_lock else R.drawable.ic_warning) },
        )
        SwitchRow(
            stringResource(R.string.key_control), stringResource(R.string.key_control_text), state.allowControl, !state.waitingForBrowser, actions.onAllowControl,
        )
    }
    FailureText(state)
    if (state.waitingForBrowser) {
        LoadingCard(stringResource(R.string.key_waiting))
        QuietButton(stringResource(R.string.cancel), actions.onCancelBrowser)
        return
    }
    PillButton(stringResource(R.string.key_open_browser), actions.onOpenBrowser, icon = R.drawable.ic_arrow_square_out, busy = state.busy)
    if (!manual) {
        QuietButton(stringResource(R.string.key_manual), { manual = true })
    } else {
        Text(stringResource(R.string.key_manual_text), color = Raid.colors.muted, style = MaterialTheme.typography.bodyMedium)
        InputField(key, { key = it }, stringResource(R.string.key_label), KeyboardType.Password, { actions.onSubmitKey(key) }, secret = true)
        PillButton(stringResource(R.string.key_save), { actions.onSubmitKey(key) }, enabled = key.isNotBlank(), busy = state.busy)
    }
}
