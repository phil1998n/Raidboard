// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.Manifest
import android.app.Application
import android.app.LocaleManager
import android.content.Context
import android.os.LocaleList
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "de-w411dp-h2400dp")
class LanguageTest {
    /** Robolectric erteilt auch einfache Berechtigungen aus dem Manifest nicht von selbst. */
    @get:Rule(order = 0) val permissions = object : ExternalResource() {
        override fun before() = shadowOf(ApplicationProvider.getApplicationContext<Application>())
            .grantPermissions(Manifest.permission.HIDE_OVERLAY_WINDOWS)
    }

    @get:Rule(order = 1) val compose = createAndroidComposeRule<MainActivity>()

    private val context = ApplicationProvider.getApplicationContext<Context>()

    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)

    private fun openSettings() {
        waitFor("Erst die Demo ansehen")
        compose.onNodeWithText("Erst die Demo ansehen").performClick()
        compose.waitUntilAtLeastOneExists(hasContentDescription("Einstellungen"), 10_000)
        compose.onNode(hasContentDescription("Einstellungen") and hasClickAction()).performClick()
        waitFor("Sprache")
    }

    /** Vor Android 13 merkt sich die App die Sprache selbst und erstellt die Activity neu. */
    @Test @Config(sdk = [28]) fun switchesToSpanishAndBackOnOldAndroid() {
        openSettings()
        waitFor("Wie im System")
        compose.onNodeWithText("Sprache").performClick()
        waitFor("Español")
        compose.onNodeWithText("Español").performClick()
        waitFor("Ajustes")
        waitFor("Bloqueo de la app")
        compose.onNodeWithText("Idioma").performClick()
        waitFor("Idioma del sistema")
        compose.onNodeWithText("Idioma del sistema").performClick()
        waitFor("App-Sperre")
        assertNull(LanguageStore(context).override())
    }

    /** Ab Android 13 landet die Wahl beim System. */
    @Test fun handsTheChoiceToAndroid() {
        val system = context.getSystemService(LocaleManager::class.java)
        val store = LanguageStore(context)
        store.set(AppLanguage.SPANISH)
        assertEquals("es", system.applicationLocales.toLanguageTags())
        assertEquals(AppLanguage.SPANISH, store.current)
        system.applicationLocales = LocaleList.forLanguageTags("de-AT")
        assertEquals(AppLanguage.GERMAN, store.current)
        store.set(AppLanguage.SYSTEM)
        assertEquals(AppLanguage.SYSTEM, store.current)
    }

    @Test fun creditsNameTheAuthorAndLeadToTheLicenses() {
        openSettings()
        compose.onNodeWithText("Credits").performClick()
        waitFor("Philipp Niebler")
        waitFor("GNU GPL 3.0")
        compose.onNodeWithText("Lizenzen").performClick()
        waitFor("Keep the credits")
    }
}
