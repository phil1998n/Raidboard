// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.util.Log
import java.util.Timer
import kotlin.concurrent.schedule
import org.junit.rules.TestWatcher
import org.junit.runner.Description

/** Schreibt nach 90 Sekunden auf, woran alle Threads hängen. Der Testbericht zeigt sonst nur den wartenden Test. */
class HangReport : TestWatcher() {
    private var timer: Timer? = null

    override fun starting(description: Description) {
        Log.i(TAG, "start ${description.methodName}")
        timer = Timer(true).apply {
            schedule(90_000) {
                for ((thread, stack) in Thread.getAllStackTraces()) {
                    if (stack.isEmpty()) continue
                    Log.w(TAG, "${description.methodName}: ${thread.name} (${thread.state})")
                    stack.take(40).forEach { Log.w(TAG, "    at $it") }
                }
            }
        }
    }

    override fun finished(description: Description) {
        timer?.cancel()
        Log.i(TAG, "end ${description.methodName}")
    }

    private companion object {
        const val TAG = "DeviceTest"
    }
}
