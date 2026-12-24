// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.view.View
import androidx.activity.ComponentActivity
import androidx.compose.material3.Text
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.ui.components.FloatingSheet
import io.github.phil1998n.raidboard.ui.theme.RaidboardTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/** Ein Blatt weicht der Tastatur und den Leisten von Android aus und lässt sich dann noch bis zum Ende scrollen. */
@RunWith(AndroidJUnit4::class)
@Config(qualifiers = "de-w411dp-h800dp-mdpi")
class SheetKeyboardTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun node(text: String) = compose.onNodeWithText(text).fetchSemanticsNode()
    private fun window(): View = (node("Zeile 0").root as ViewRootForTest).view

    private fun show(lines: Int) = compose.setContent { RaidboardTheme { FloatingSheet({}) { repeat(lines) { Text("Zeile $it") } } } }

    private fun insets(keyboard: Int) {
        val insets = WindowInsetsCompat.Builder()
            .setInsets(WindowInsetsCompat.Type.statusBars(), Insets.of(0, STATUS, 0, 0))
            .setInsets(WindowInsetsCompat.Type.navigationBars(), Insets.of(0, 0, 0, NAVIGATION))
            .setInsets(WindowInsetsCompat.Type.ime(), Insets.of(0, 0, 0, keyboard)).build()
        compose.runOnUiThread { ViewCompat.dispatchApplyWindowInsets(window(), insets) }
        compose.waitForIdle()
    }

    private fun top(text: String) = node(text).positionInWindow.y
    private fun bottom(text: String) = node(text).run { positionInWindow.y + size.height }

    @Test fun aLongSheetScrollsToItsEndAboveTheKeyboard() {
        show(40)
        for (keyboard in listOf(0, 300)) {
            insets(keyboard)
            compose.onNodeWithText("Zeile 39").performScrollTo()
            assertTrue("Tastatur $keyboard: ${bottom("Zeile 39")}", bottom("Zeile 39") <= window().height - maxOf(keyboard, NAVIGATION))
            compose.onNodeWithText("Zeile 0").performScrollTo()
            assertTrue("Tastatur $keyboard: ${top("Zeile 0")}", top("Zeile 0") >= STATUS)
        }
    }

    @Test fun aShortSheetMovesUp() {
        show(3)
        insets(0)
        val before = bottom("Zeile 2")
        assertTrue("$before", before > window().height - NAVIGATION - 100)
        insets(300)
        assertTrue("${bottom("Zeile 2")}", bottom("Zeile 2") <= window().height - 300)
    }

    private companion object {
        const val STATUS = 40
        const val NAVIGATION = 24
    }
}
