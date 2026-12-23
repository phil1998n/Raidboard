// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.Manifest
import android.app.Application
import android.content.Intent
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.time.Duration
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowSystemClock

/** Wie lange die Bestätigung nach dem Verlassen der App gilt. */
@RunWith(AndroidJUnit4::class)
class LockTimeoutTest {
    private fun unlockedAfter(seconds: Long, leave: (MainActivity) -> Unit): Boolean {
        // Android gewährt dieses Recht bei der Installation, Robolectric nicht.
        shadowOf(ApplicationProvider.getApplicationContext<Application>()).grantPermissions(Manifest.permission.HIDE_OVERLAY_WINDOWS)
        val controller = Robolectric.buildActivity(MainActivity::class.java).setup()
        val lock = ViewModelProvider(controller.get())[LockState::class.java]
        lock.unlocked = true
        leave(controller.get())
        controller.pause().stop()
        ShadowSystemClock.advanceBy(Duration.ofSeconds(seconds))
        controller.start().resume()
        return lock.unlocked
    }

    @Test fun locksAfterThirtySeconds() = assertFalse(unlockedAfter(60) {})
    @Test fun staysOpenForAShortBreak() = assertTrue(unlockedAfter(10) {})

    @Test fun aFileChooserMayTakeLonger() =
        assertTrue(unlockedAfter(60) { @Suppress("DEPRECATION") it.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT), 1) })

    /** Android leitet auch startActivity() durch startActivityForResult(), mit der Nummer -1. */
    @Test fun openingTheBrowserIsAnOrdinaryBreak() = assertFalse(unlockedAfter(60) { it.openWebPage("https://example.org") })
}
