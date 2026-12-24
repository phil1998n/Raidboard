// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.LocaleList
import androidx.annotation.RequiresApi
import androidx.core.content.edit
import java.util.Locale

/** Sprachen der App. Die Namen stehen immer in der eigenen Sprache, damit jeder seine wiederfindet. */
enum class AppLanguage(val tag: String?, val label: String?) {
    SYSTEM(null, null),
    GERMAN("de", "Deutsch"),
    ENGLISH("en", "English"),
    SPANISH("es", "Español"),
    ;

    companion object {
        fun of(language: String?): AppLanguage = entries.firstOrNull { it.tag != null && it.tag == language } ?: SYSTEM
    }
}

/**
 * Ab Android 13 merkt sich das System die Sprache, sie steht dann auch in den Android-Einstellungen der App.
 * Davor merkt die App sie sich selbst und setzt sie, bevor die Activity Texte lädt.
 */
class LanguageStore(private val context: Context) {
    private val preferences get() = context.getSharedPreferences("language", Context.MODE_PRIVATE)

    val current: AppLanguage
        get() = AppLanguage.of(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) systemManager.applicationLocales[0]?.language
            else preferences.getString(KEY, null),
        )

    /** Liefert `true`, wenn die Activity sich selbst neu erstellen muss. Ab Android 13 macht das System das. */
    fun set(language: AppLanguage): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            systemManager.applicationLocales = language.tag?.let(LocaleList::forLanguageTags) ?: LocaleList.getEmptyLocaleList()
            return false
        }
        preferences.edit(commit = true) { putString(KEY, language.tag) }
        return true
    }

    /** Nur die Sprache, alles andere übernimmt Android weiter vom Gerät. `null`, wenn nichts zu setzen ist. */
    fun override(): Configuration? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) return null
        val tag = current.tag ?: return null
        // Die Vorgabe wäre 1 und würde die Schriftgröße aus den Android-Einstellungen überschreiben.
        return Configuration().apply { fontScale = 0f; setLocale(Locale.forLanguageTag(tag)) }
    }

    @get:RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private val systemManager get() = context.getSystemService(LocaleManager::class.java)

    private companion object {
        const val KEY = "tag"
    }
}

/** Für Widgets und Benachrichtigungen: Vor Android 13 kennt nur die App ihre Sprache, nicht der Kontext der Anwendung. */
internal fun Context.inAppLanguage(): Context = LanguageStore(this).override()?.let(::createConfigurationContext) ?: this
