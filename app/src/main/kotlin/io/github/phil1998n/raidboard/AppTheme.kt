// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import androidx.core.content.edit

/** Hell, dunkel oder wie im System. */
enum class AppTheme { SYSTEM, LIGHT, DARK }

/**
 * Ab Android 12 übernimmt das System die Wahl, dann passt auch schon der Startbildschirm der App.
 * Davor setzt die App sie selbst, bevor die Activity Farben lädt.
 */
class ThemeStore(private val context: Context) {
    private val preferences get() = context.getSharedPreferences("theme", Context.MODE_PRIVATE)

    val current: AppTheme
        get() = preferences.getString(KEY, null).let { name -> AppTheme.entries.firstOrNull { it.name == name } } ?: AppTheme.SYSTEM

    /** Liefert `true`, wenn die Activity sich selbst neu erstellen muss. Ab Android 12 macht das System das. */
    fun set(theme: AppTheme): Boolean {
        preferences.edit(commit = true) { putString(KEY, theme.name) }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        context.getSystemService(UiModeManager::class.java).setApplicationNightMode(
            when (theme) {
                AppTheme.SYSTEM -> UiModeManager.MODE_NIGHT_AUTO
                AppTheme.LIGHT -> UiModeManager.MODE_NIGHT_NO
                AppTheme.DARK -> UiModeManager.MODE_NIGHT_YES
            },
        )
        return false
    }

    /** `null`, wenn nichts zu setzen ist. */
    fun override(): Configuration? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return null
        val night = when (current) {
            AppTheme.SYSTEM -> return null
            AppTheme.LIGHT -> Configuration.UI_MODE_NIGHT_NO
            AppTheme.DARK -> Configuration.UI_MODE_NIGHT_YES
        }
        // Die Vorgabe wäre 1 und würde die Schriftgröße aus den Android-Einstellungen überschreiben.
        return Configuration().apply { fontScale = 0f; uiMode = night }
    }

    private companion object {
        const val KEY = "theme"
    }
}

/** Sprache und Design in einem, denn Android nimmt je Activity nur eine Änderung an. */
internal fun activityOverride(context: Context): Configuration? {
    val language = LanguageStore(context).override()
    val theme = ThemeStore(context).override() ?: return language
    return (language ?: return theme).apply { uiMode = theme.uiMode }
}
