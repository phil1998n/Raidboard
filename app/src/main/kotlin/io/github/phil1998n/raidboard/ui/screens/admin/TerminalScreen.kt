// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.admin

import android.content.ClipboardManager
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.SshFailure
import io.github.phil1998n.raidboard.domain.TerminalTarget
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.setup.InputField
import io.github.phil1998n.raidboard.ui.state.TerminalState
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import org.connectbot.terminal.ModifierManager
import org.connectbot.terminal.Terminal
import org.connectbot.terminal.TerminalEmulator
import org.connectbot.terminal.VTermKey

class TerminalActions(
    val onConnect: () -> Unit,
    val onSignIn: (password: String, installKey: Boolean) -> Unit,
    val onTrustHost: (String) -> Unit,
    val onPort: (Int) -> Unit,
    /** Öffnet die Seite, auf der Unraid SSH einschaltet. */
    val onTurnOnSsh: () -> Unit,
    /** Schreibt das vollständige Log in die gewählte Datei. */
    val onSaveLog: (Uri) -> Unit,
    val onBack: () -> Unit,
)

private val TerminalBackground = Color(0xFF121111)
private val TerminalText = Color(0xFFF6F4F3)

@Composable
fun TerminalScreen(serverName: String, target: TerminalTarget, state: TerminalState, actions: TerminalActions, modifier: Modifier = Modifier) {
    val title = target.container ?: "SSH · $serverName"
    if (state is TerminalState.Open) return OpenTerminal(title, state, actions, modifier)
    if (state is TerminalState.Log) return LogView(title, state, actions, modifier)
    SshConnectScreen(serverName, title, state, actions, modifier)
}

/** Alles, was vor einer root-Verbindung und nach ihrem Ende zu sehen ist. */
@Composable
fun SshConnectScreen(serverName: String, title: String, state: TerminalState, actions: TerminalActions, modifier: Modifier = Modifier) {
    ScreenList(modifier.imePadding()) {
        block("header") { SubpageHeader(title, actions.onBack) }
        block("state") {
            when (state) {
                TerminalState.Connecting, TerminalState.Files, is TerminalState.Open, is TerminalState.Log -> LoadingCard(stringResource(R.string.terminal_connecting))
                is TerminalState.ConfirmHost -> ConfirmHost(state, actions)
                is TerminalState.Login -> Login(serverName, state, actions)
                is TerminalState.Ended -> MessageCard(
                    R.drawable.ic_terminal_window, null, stringResource(if (state.noShell) R.string.container_no_shell else R.string.terminal_ended),
                ) {
                    PillButton(stringResource(R.string.terminal_reconnect), actions.onConnect, icon = R.drawable.ic_arrow_clockwise)
                }
                is TerminalState.Failed -> Failed(state, actions)
            }
        }
    }
}

@Composable
private fun ConfirmHost(state: TerminalState.ConfirmHost, actions: TerminalActions) = RaidCard(gap = 20.dp) {
    SheetTitle(
        stringResource(if (state.changed) R.string.host_changed_title else R.string.host_new_title),
        stringResource(if (state.changed) R.string.host_changed_text else R.string.host_new_text),
    )
    SelectionContainer {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(state.fingerprint, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.titleSmall)
            Text(fingerprintCommand(state.hostKey), fontFamily = FontFamily.Monospace, color = Raid.colors.muted, style = MaterialTheme.typography.bodySmall)
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (state.changed) {
            // Ein neuer Schlüssel kann auch ein fremdes Gerät sein. Betont ist deshalb der sichere Weg.
            PillButton(stringResource(R.string.cancel), actions.onBack, icon = R.drawable.ic_x)
            QuietButton(stringResource(R.string.host_trust_changed), { actions.onTrustHost(state.hostKey) }, color = Raid.colors.bad)
        } else {
            PillButton(stringResource(R.string.host_trust), { actions.onTrustHost(state.hostKey) }, icon = R.drawable.ic_shield_check)
            QuietButton(stringResource(R.string.cancel), actions.onBack)
        }
    }
}

private fun fingerprintCommand(hostKey: String): String {
    val file = if (hostKey.startsWith("ecdsa")) "ecdsa" else "rsa"
    return "ssh-keygen -lf /etc/ssh/ssh_host_${file}_key.pub"
}

@Composable
private fun Login(serverName: String, state: TerminalState.Login, actions: TerminalActions) = RaidCard(gap = 20.dp) {
    // Bewusst nur im Speicher: Das Passwort gehört nicht in den gespeicherten Bildschirmzustand.
    var password by remember { mutableStateOf("") }
    // Der Schlüssel ist ein dauerhafter root-Zugang, deshalb nur auf ausdrücklichen Wunsch.
    var installKey by remember { mutableStateOf(false) }
    val submit = { if (password.isNotEmpty()) actions.onSignIn(password, installKey) }
    SheetTitle(stringResource(R.string.ssh_login_title), stringResource(R.string.ssh_login_text, serverName))
    InputField(
        password, { password = it }, stringResource(R.string.root_password), KeyboardType.Password, submit,
        error = if (state.rejected) stringResource(R.string.ssh_rejected) else null, secret = true, container = Raid.colors.soft,
    )
    SwitchRow(stringResource(R.string.ssh_install_key), stringResource(R.string.ssh_install_key_text), installKey, true, { installKey = it })
    PillButton(stringResource(R.string.connect), submit, icon = R.drawable.ic_key, enabled = password.isNotEmpty())
}

@Composable
private fun Failed(state: TerminalState.Failed, actions: TerminalActions) = Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
    val failure = state.failure
    MessageCard(
        if (failure is SshFailure.ViewOnly) R.drawable.ic_eye else R.drawable.ic_warning, null,
        when (failure) {
            is SshFailure.Unreachable -> stringResource(R.string.ssh_unreachable)
            is SshFailure.Refused -> stringResource(R.string.ssh_refused)
            is SshFailure.Incompatible -> stringResource(R.string.ssh_incompatible)
            is SshFailure.ViewOnly -> stringResource(R.string.admin_view_only)
            else -> stringResource(R.string.ssh_failed, failure.message.orEmpty())
        },
        actions = if (failure is SshFailure.ViewOnly) null else {
            {
                PillButton(stringResource(R.string.retry), actions.onConnect, icon = R.drawable.ic_arrow_clockwise)
                if (failure is SshFailure.Refused) QuietButton(stringResource(R.string.ssh_turn_on), actions.onTurnOnSsh)
            }
        },
    )
    if (failure is SshFailure.Unreachable || failure is SshFailure.Refused) RaidCard {
        var port by remember { mutableStateOf(state.port.toString()) }
        val valid = port.toIntOrNull()?.takeIf { it in 1..65535 }
        val submit = { if (valid != null) actions.onPort(valid) }
        InputField(port, { port = it.filter(Char::isDigit).take(5) }, stringResource(R.string.ssh_port), KeyboardType.Number, submit, container = Raid.colors.soft)
        if (valid != null && valid != state.port) PillButton(stringResource(R.string.connect), submit)
    }
}

/** Umschalttasten der Leiste. Sie gelten für die nächste Taste. */
private class StickyKeys : ModifierManager {
    var ctrl by mutableStateOf(false)
    var alt by mutableStateOf(false)
    override fun isCtrlActive() = ctrl
    override fun isAltActive() = alt
    override fun isShiftActive() = false
    override fun clearTransients() {
        ctrl = false
        alt = false
    }

    /** Bits wie in libvterm. */
    val mask get() = (if (alt) 2 else 0) or (if (ctrl) 4 else 0)
}

@Composable
private fun OpenTerminal(title: String, state: TerminalState.Open, actions: TerminalActions, modifier: Modifier) {
    val sticky = remember { StickyKeys() }
    val focus = remember { FocusRequester() }
    val context = LocalContext.current
    val paste = {
        context.getSystemService(ClipboardManager::class.java).primaryClip?.takeIf { it.itemCount > 0 }
            ?.getItemAt(0)?.coerceToText(context)?.toString()?.takeIf(String::isNotEmpty)?.let(state.emulator::pasteText)
        Unit
    }
    Column(modifier.fillMaxSize().background(TerminalBackground).windowInsetsPadding(WindowInsets.safeDrawing)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            RoundButton(R.drawable.ic_arrow_left, stringResource(R.string.back), actions.onBack, container = KeyColor, content = TerminalText, size = 48.dp)
            Text(title, Modifier.weight(1f), color = TerminalText, style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (state.keyNotInstalled) Muted(stringResource(R.string.ssh_key_failed), Modifier.padding(horizontal = 16.dp, vertical = 6.dp), color = Orange)
        Terminal(
            state.emulator, Modifier.weight(1f).fillMaxWidth(), initialFontSize = 13.sp,
            backgroundColor = TerminalBackground, foregroundColor = TerminalText,
            keyboardEnabled = true, focusRequester = focus, modifierManager = sticky, onPasteRequest = paste,
        )
        KeyBar(state.emulator, sticky, paste)
    }
}

private val KeyColor = Color(0xFF2D2A29)

/** Tasten, die eine Handytastatur nicht hat. */
@Composable
private fun KeyBar(emulator: TerminalEmulator, sticky: StickyKeys, onPaste: () -> Unit) = Row(
    Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 8.dp, vertical = 6.dp), Arrangement.spacedBy(6.dp),
) {
    fun key(code: Int): () -> Unit = {
        emulator.dispatchKey(sticky.mask, code)
        sticky.clearTransients()
    }
    fun character(char: Char): () -> Unit = {
        emulator.dispatchCharacter(sticky.mask, char.code)
        sticky.clearTransients()
    }
    Key("Esc", onClick = key(VTermKey.ESCAPE))
    Key("Tab", onClick = key(VTermKey.TAB))
    Key("Ctrl", active = sticky.ctrl) { sticky.ctrl = !sticky.ctrl }
    Key("Alt", active = sticky.alt) { sticky.alt = !sticky.alt }
    Key("←", onClick = key(VTermKey.LEFT))
    Key("↑", onClick = key(VTermKey.UP))
    Key("↓", onClick = key(VTermKey.DOWN))
    Key("→", onClick = key(VTermKey.RIGHT))
    listOf('/', '-', '|', '~').forEach { Key(it.toString(), onClick = character(it)) }
    Key(stringResource(R.string.terminal_paste), onClick = onPaste)
    Key("Home", onClick = key(VTermKey.HOME))
    Key("End", onClick = key(VTermKey.END))
    Key("PgUp", onClick = key(VTermKey.PAGEUP))
    Key("PgDn", onClick = key(VTermKey.PAGEDOWN))
}

@Composable
private fun Key(label: String, active: Boolean? = null, onClick: () -> Unit) {
    val state = active?.let { stringResource(if (it) R.string.yes else R.string.no) }
    Box(
        Modifier.defaultMinSize(48.dp, 48.dp).clip(RoundedCornerShape(16.dp)).background(if (active == true) Orange else KeyColor)
            .clickable(role = Role.Button, onClick = onClick).semantics { if (state != null) stateDescription = state; contentDescription = label }
            .padding(horizontal = 12.dp),
        Alignment.Center,
    ) { Text(label, color = if (active == true) Color(0xFF1C1B1B) else TerminalText, style = MaterialTheme.typography.labelMedium) }
}
