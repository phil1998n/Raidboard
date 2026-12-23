// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import mockwebserver3.MockResponse

/**
 * Richtet über die Oberfläche einen Server mit selbst erstelltem Zertifikat ein, erst mit falschem Schlüssel.
 * Läuft lokal und auf dem Gerät. Nur dort verbietet Android Netzwerkzugriffe auf dem Haupt-Thread.
 */
@OptIn(ExperimentalTestApi::class)
fun ComposeTestRule.connectServer(url: String, unraid: FakeUnraid, string: (Int) -> String) {
    fun waitFor(id: Int) = waitUntilAtLeastOneExists(hasText(string(id)), 20_000)
    fun press(id: Int) {
        waitFor(id)
        onNodeWithText(string(id)).performScrollTo().performClick()
    }

    press(R.string.welcome_connect)
    waitFor(R.string.add_check)
    onNode(hasSetTextAction()).performTextInput(url)
    press(R.string.add_check)
    waitFor(R.string.cert_title)
    press(R.string.cert_trust)

    press(R.string.key_manual)
    unraid.answers["Identity"] = {
        MockResponse.Builder().code(401).addHeader("Content-Type", "application/json")
            .body("""{"errors":[{"message":"API key validation failed","extensions":{"code":"UNAUTHENTICATED"}}],"data":null}""")
            .build()
    }
    onNode(hasSetTextAction()).performScrollTo().performTextInput("wrong")
    press(R.string.key_save)
    waitFor(R.string.fail_key_rejected)

    unraid.answers.remove("Identity")
    onNode(hasSetTextAction()).performScrollTo().performTextReplacement("secret-key")
    press(R.string.key_save)
    waitUntilAtLeastOneExists(hasText("Tower", substring = true), 20_000)
    waitFor(R.string.hero_free)
}
