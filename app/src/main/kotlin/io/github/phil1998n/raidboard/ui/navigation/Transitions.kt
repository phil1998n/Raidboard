// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.navigation

import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.IntOffset
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import io.github.phil1998n.raidboard.ui.theme.Raid

/** Kurze Übergänge ohne Skalieren: Unterseiten schieben sich darüber und beim Zurückgehen wieder weg. */
object Transitions {
    private const val SLIDE = 220
    private const val FADE_OUT = 70
    private const val FADE_IN = 130

    /** Die Seite darunter wandert nur ein Stück mit. */
    private const val BEHIND = 5

    /** Zwischen den Bereichen der unteren Leiste, die gleichrangig sind. */
    val switchIn: EnterTransition = fadeIn(tween(FADE_IN, FADE_OUT, LinearEasing))
    val switchOut: ExitTransition = fadeOut(tween(FADE_OUT, easing = LinearEasing))

    val openIn: EnterTransition = slideInHorizontally(slide(FastOutSlowInEasing)) { it }
    val openOut: ExitTransition = slideOutHorizontally(slide(FastOutSlowInEasing)) { -it / BEHIND }

    val backIn: EnterTransition = slideInHorizontally(slide(FastOutSlowInEasing)) { -it / BEHIND }
    val backOut: ExitTransition = slideOutHorizontally(slide(FastOutSlowInEasing)) { it }

    /** Bei der Zurück-Geste gleichmäßig, damit die Seite dem Finger folgt. */
    val gestureIn: EnterTransition = slideInHorizontally(slide(LinearEasing)) { -it / BEHIND }
    val gestureOut: ExitTransition = slideOutHorizontally(slide(LinearEasing)) { it }

    private fun slide(easing: Easing) = tween<IntOffset>(SLIDE, easing = easing)
}

/** Seite mit eigenem Hintergrund, sonst schiene beim Schieben die andere durch. */
inline fun <reified T : Any> NavGraphBuilder.page(noinline content: @Composable (NavBackStackEntry) -> Unit) = composable<T> { entry ->
    Box(Modifier.fillMaxSize().background(Raid.colors.background)) { content(entry) }
}
