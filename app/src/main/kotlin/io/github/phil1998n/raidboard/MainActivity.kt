// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.Manifest
import android.app.KeyguardManager
import android.app.StatusBarManager
import android.appwidget.AppWidgetManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import android.view.WindowManager
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.material3.Surface
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.core.app.NotificationManagerCompat
import androidx.core.net.toUri
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.phil1998n.raidboard.tile.ServerTile
import io.github.phil1998n.raidboard.ui.navigation.Platform
import io.github.phil1998n.raidboard.ui.navigation.RaidboardApp
import io.github.phil1998n.raidboard.ui.screens.lock.LockScreen
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import io.github.phil1998n.raidboard.watch.Watcher
import io.github.phil1998n.raidboard.widget.ServerWidget

/** Beim Drehen bleibt die App entsperrt, nach einem Neustart des Prozesses nicht. */
class LockState : ViewModel() {
    var unlocked by mutableStateOf(false)
    var stoppedAt: Long? = null

    /** Dateiauswahl und Ähnliches öffnet die App selbst. Dafür ist etwas mehr Zeit, sonst ginge ein Upload verloren. */
    var awaitsResult = false
}

/** Zählt mit: Terminal und Anmeldeblatt können zugleich offen sein, und keins darf den Schutz des anderen aufheben. */
class ScreenProtection {
    private var requests by mutableIntStateOf(0)
    val active: Boolean get() = requests > 0

    fun request(protect: Boolean) {
        requests += if (protect) 1 else -1
    }
}

class MainActivity : FragmentActivity(), Platform {
    private val lock by viewModels<LockState>()
    private val protection = ScreenProtection()

    private val languages by lazy { LanguageStore(applicationContext) }
    private val themes by lazy { ThemeStore(applicationContext) }

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        activityOverride(base)?.let(::applyOverrideConfiguration)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Andere Apps dürfen beim Start keinen Bildschirm vorgeben. Navigation würde ihn sonst aus den Extras lesen.
        intent = Intent(intent).setData(null).replaceExtras(null as Bundle?)
        enableEdgeToEdge()
        // Andere Apps dürfen keine Fenster über Rückfragen wie den Array-Stopp legen.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) window.setHideOverlayWindows(true)
        val container = (application as RaidboardApplication).container
        setContent {
            RaidboardTheme {
                // Bewahrt Navigation und Eingaben, während die Sperre die Oberfläche ersetzt.
                val saved = rememberSaveableStateHolder()
                val data = container.store.data.collectAsStateWithLifecycle().value
                Surface {
                    if (data == null) return@Surface
                    // Kein Vorschaubild in der App-Übersicht, solange die Sperre an ist oder ein Schlüssel sichtbar sein kann.
                    val secure = data.lockEnabled || protection.active
                    LaunchedEffect(secure) {
                        if (secure) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    }
                    // Ohne Displaysperre auf dem Gerät gäbe es keinen Weg zurück in die App.
                    if (!data.lockEnabled || lock.unlocked || !lockAvailable) {
                        saved.SaveableStateProvider("app") { RaidboardApp(container, this@MainActivity) }
                    } else {
                        LaunchedEffect(Unit) { authenticate { lock.unlocked = true } }
                        LockScreen(onUnlock = { authenticate { lock.unlocked = true } })
                    }
                }
            }
        }
    }

    override fun onStop() {
        super.onStop()
        lock.stoppedAt = SystemClock.elapsedRealtime()
    }

    override fun onStart() {
        super.onStart()
        val away = lock.stoppedAt?.let { SystemClock.elapsedRealtime() - it } ?: return
        if (away > if (lock.awaitsResult) LOCK_AFTER_RESULT_MILLIS else LOCK_AFTER_MILLIS) lock.unlocked = false
    }

    override fun onResume() {
        super.onResume()
        lock.awaitsResult = false
    }

    @Deprecated("Nur überschrieben, weil jeder Aufruf mit Ergebnis hier vorbeikommt.")
    override fun startActivityForResult(intent: Intent, requestCode: Int, options: Bundle?) {
        @Suppress("DEPRECATION")
        super.startActivityForResult(intent, requestCode, options)
        // Auch startActivity() kommt hier an, mit negativer Nummer. Für den Browser gilt die normale Frist.
        if (requestCode >= 0) lock.awaitsResult = true
    }

    override val language: AppLanguage get() = languages.current

    override fun setLanguage(language: AppLanguage) {
        if (languages.set(language)) recreate()
        (application as RaidboardApplication).redrawWidgets()
    }

    override val theme: AppTheme get() = themes.current

    override fun setTheme(theme: AppTheme) {
        if (themes.set(theme)) recreate()
    }

    override val canAddWidget: Boolean
        get() = AppWidgetManager.getInstance(this)?.isRequestPinAppWidgetSupported == true

    override fun addWidget() {
        AppWidgetManager.getInstance(this)?.requestPinAppWidget(ComponentName(this, ServerWidget::class.java), null, null)
    }

    override val canAddTile: Boolean get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU

    override fun addTile() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val texts = inAppLanguage()
        getSystemService(StatusBarManager::class.java).requestAddTileService(
            ComponentName(this, ServerTile::class.java), texts.getString(R.string.tile_label), Icon.createWithResource(this, R.drawable.ic_hard_drives), mainExecutor,
        ) {}
    }

    override val watcher: Watcher get() = (application as RaidboardApplication).watcher

    // Vor Android 13 gibt es die Berechtigung nicht, dann antwortet Android sofort mit „erlaubt“.
    private var onNotificationsAnswered: () -> Unit = {}
    private val notificationPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { onNotificationsAnswered() }

    override val notificationsAllowed: Boolean get() = NotificationManagerCompat.from(this).areNotificationsEnabled()

    override fun askForNotifications(onAnswered: () -> Unit) {
        if (notificationsAllowed || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return onAnswered()
        onNotificationsAnswered = onAnswered
        notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
    }

    override fun openNotificationSettings() = try {
        startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
    } catch (_: ActivityNotFoundException) {
        // Manche Geräte haben diese Seite nicht.
    }

    override val lockAvailable: Boolean
        // Nicht canAuthenticate(): Das kann vorübergehend fehlschlagen, und dann stünde die App offen.
        get() = getSystemService(KeyguardManager::class.java).isDeviceSecure

    override fun confirmLockChange(onConfirmed: () -> Unit) {
        if (!lockAvailable) return onConfirmed()
        authenticate {
            lock.unlocked = true
            onConfirmed()
        }
    }

    override val ownerConfirmed: Boolean get() = lock.unlocked || !lockAvailable

    override fun confirmOwner(onConfirmed: () -> Unit) {
        if (ownerConfirmed) return onConfirmed()
        authenticate(R.string.owner_confirm_text) {
            lock.unlocked = true
            onConfirmed()
        }
    }

    override fun protectScreen(protect: Boolean) = protection.request(protect)

    override fun openWebPage(url: String, private: Boolean): Boolean = try {
        CustomTabsIntent.Builder().setEphemeralBrowsingEnabled(private).build().launchUrl(this, url.toUri())
        true
    } catch (_: ActivityNotFoundException) {
        false
    }

    /** Schließt den Browser-Tab, der über der App liegt. */
    override fun returnToApp() {
        startActivity(
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        )
    }

    private companion object {
        const val LOCK_AFTER_MILLIS = 30_000L
        const val LOCK_AFTER_RESULT_MILLIS = 5 * 60_000L
    }
}
