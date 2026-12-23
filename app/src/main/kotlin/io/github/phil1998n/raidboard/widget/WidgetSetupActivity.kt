// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.widget

import android.app.Activity
import android.app.KeyguardManager
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import io.github.phil1998n.raidboard.LanguageStore
import io.github.phil1998n.raidboard.LockState
import io.github.phil1998n.raidboard.MainActivity
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.RaidboardApplication
import io.github.phil1998n.raidboard.authenticate
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.store.AppData
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.lock.LockScreen
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import kotlinx.coroutines.launch

/** Serverwahl beim Ablegen und beim späteren Ändern eines Widgets. Verlangt bei aktiver App-Sperre dasselbe wie die App. */
class WidgetSetupActivity : FragmentActivity() {
    private val lock by viewModels<LockState>()

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        LanguageStore(base).override()?.let(::applyOverrideConfiguration)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val application = application as RaidboardApplication
        val widgets = application.widgets
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        val result = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        // Gilt, bis jemand auf „Fertig“ tippt. Ohne das legte der Startbildschirm auch nach „Zurück“ ein Widget ab.
        setResult(Activity.RESULT_CANCELED, result)
        if (id !in widgets.ids) return finish()
        enableEdgeToEdge()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) window.setHideOverlayWindows(true)

        fun save(settings: WidgetSettings) {
            lifecycleScope.launch {
                // Ließ sich die Auswahl nicht speichern, gilt die Einrichtung als abgebrochen.
                if (attempt { widgets.configure(id, settings) }.isSuccess) setResult(Activity.RESULT_OK, result)
                finish()
            }
        }
        setContent {
            RaidboardTheme {
                val data = application.container.store.data.collectAsStateWithLifecycle().value
                val known by produceState<Result<WidgetSettings?>?>(null) { value = Result.success(widgets.settings(id)) }
                Surface(Modifier.fillMaxSize()) {
                    val app = data ?: return@Surface
                    val settings = known ?: return@Surface
                    LaunchedEffect(app.lockEnabled) { if (app.lockEnabled) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE) }
                    val secured = app.lockEnabled && getSystemService(KeyguardManager::class.java).isDeviceSecure
                    if (secured && !lock.unlocked) {
                        val unlock = { authenticate { lock.unlocked = true } }
                        LaunchedEffect(Unit) { unlock() }
                        LockScreen(unlock)
                    } else {
                        WidgetSetup(app, settings.getOrNull(), ::save, ::openApp)
                    }
                }
            }
        }
    }

    override fun onStop() {
        super.onStop()
        if (!isChangingConfigurations) lock.unlocked = false
    }

    private fun openApp() {
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        finish()
    }
}

@Composable
internal fun WidgetSetup(app: AppData, current: WidgetSettings?, onSave: (WidgetSettings) -> Unit, onConnect: () -> Unit) {
    // Gibt es nichts zu entscheiden, legt der Startbildschirm das Widget ohne Umweg ab.
    val only = app.servers.singleOrNull()?.takeIf { current == null && !app.lockEnabled && it.addresses.all { address -> address.isEncrypted } }
    if (only != null) {
        LaunchedEffect(Unit) { onSave(WidgetSettings(only.id)) }
        return
    }
    val offered = app.servers + Server.demo()
    var chosen by rememberSaveable { mutableStateOf((current?.server ?: app.activeServer?.id).takeIf { id -> offered.any { it.id == id } } ?: offered.first().id) }
    var showWhenLocked by rememberSaveable { mutableStateOf(current?.showWhenLocked == true) }
    var http by rememberSaveable { mutableStateOf(current?.httpInBackground == true) }
    val unencrypted = offered.first { it.id == chosen }.addresses.any { !it.isEncrypted }
    ScreenList {
        block("header") { ScreenHeader(stringResource(R.string.widget_setup), stringResource(R.string.widget_setup_text)) }
        block("servers") {
            RaidCard(Modifier.fillMaxWidth()) {
                offered.forEach { server ->
                    val selected = server.id == chosen
                    IconRow(
                        if (server.isDemo) stringResource(R.string.demo_server) else server.name,
                        if (server.isDemo) stringResource(R.string.demo_text) else server.local.url.substringAfter("://"),
                        Modifier.clip(RoundedCornerShape(28.dp)).selectable(selected, role = Role.RadioButton) {
                            // Die Zustimmung gilt für genau diesen Server.
                            if (!selected) http = false
                            chosen = server.id
                        },
                        leading = {
                            val icon = if (server.isDemo) R.drawable.ic_flask else R.drawable.ic_hard_drives
                            if (selected) IconDisc(icon, container = Orange, content = Ink) else IconDisc(icon)
                        },
                        trailing = { if (selected) RaidIcon(R.drawable.ic_check, modifier = Modifier.padding(end = 6.dp)) },
                    )
                }
                if (app.servers.isEmpty()) IconRow(
                    stringResource(R.string.welcome_add), null,
                    Modifier.clip(RoundedCornerShape(28.dp)).clickable(role = Role.Button, onClick = onConnect),
                    leading = { IconDisc(R.drawable.ic_plus) },
                )
            }
        }
        if (app.lockEnabled || unencrypted) block("options") {
            RaidCard(gap = 20.dp) {
                if (app.lockEnabled) SwitchRow(
                    stringResource(R.string.widget_show_locked), stringResource(R.string.widget_show_locked_text), showWhenLocked, true, { showWhenLocked = it },
                )
                if (unencrypted) SwitchRow(stringResource(R.string.widget_http), stringResource(R.string.widget_http_text), http, true, { http = it })
            }
        }
        block("done") {
            PillButton(
                stringResource(R.string.widget_done),
                { onSave(WidgetSettings(chosen, showWhenLocked && app.lockEnabled, http && unencrypted)) }, icon = R.drawable.ic_check,
            )
        }
    }
}
