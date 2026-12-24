// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.Manifest
import android.app.Application
import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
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
class ThemeTest {
    @get:Rule(order = 0) val permissions = object : ExternalResource() {
        override fun before() = shadowOf(ApplicationProvider.getApplicationContext<Application>())
            .grantPermissions(Manifest.permission.HIDE_OVERLAY_WINDOWS)
    }

    @get:Rule(order = 1) val compose = createAndroidComposeRule<MainActivity>()

    private val context = ApplicationProvider.getApplicationContext<Context>()

    private fun waitFor(text: String) = compose.waitUntilAtLeastOneExists(hasText(text, substring = true), 10_000)

    private fun night() = compose.activity.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK

    private fun choose(name: String) {
        compose.onNodeWithText("Design").performScrollTo().performClick()
        waitFor("Das Widget auf dem Startbildschirm folgt")
        compose.onNode(hasText(name) and isSelectable()).performClick()
        compose.waitUntilDoesNotExist(hasText("Das Widget auf dem Startbildschirm folgt", substring = true), 10_000)
    }

    /** Vor Android 12 setzt die App das Design selbst und lässt dabei Sprache und Schriftgröße in Ruhe. */
    @Test @Config(sdk = [28]) fun switchesToDarkAndBackOnOldAndroid() {
        waitFor("Erst die Demo ansehen")
        compose.onNodeWithText("Erst die Demo ansehen").performClick()
        compose.waitUntilAtLeastOneExists(hasContentDescription("Einstellungen"), 10_000)
        compose.onNode(hasContentDescription("Einstellungen") and hasClickAction()).performClick()
        waitFor("Oberfläche")
        assertEquals(Configuration.UI_MODE_NIGHT_NO, night())
        choose("Dunkel")
        compose.waitUntil(10_000) { night() == Configuration.UI_MODE_NIGHT_YES }
        waitFor("Dunkel")
        LanguageStore(context).set(AppLanguage.SPANISH)
        val both = activityOverride(context)!!
        assertEquals("es", both.locales[0].language)
        assertEquals(Configuration.UI_MODE_NIGHT_YES, both.uiMode and Configuration.UI_MODE_NIGHT_MASK)
        assertEquals(0f, both.fontScale)
        LanguageStore(context).set(AppLanguage.SYSTEM)
        choose("Wie im System")
        compose.waitUntil(10_000) { night() == Configuration.UI_MODE_NIGHT_NO }
        assertNull(activityOverride(context))
    }

    /** Ab Android 12 landet die Wahl beim System. */
    @Test fun handsTheChoiceToAndroid() {
        val system = shadowOf(context.getSystemService(UiModeManager::class.java))
        val store = ThemeStore(context)
        assertEquals(AppTheme.SYSTEM, store.current)
        store.set(AppTheme.DARK)
        assertEquals(UiModeManager.MODE_NIGHT_YES, system.applicationNightMode)
        assertEquals(AppTheme.DARK, store.current)
        assertNull(activityOverride(context))
        store.set(AppTheme.SYSTEM)
        assertEquals(UiModeManager.MODE_NIGHT_AUTO, system.applicationNightMode)
    }
}
