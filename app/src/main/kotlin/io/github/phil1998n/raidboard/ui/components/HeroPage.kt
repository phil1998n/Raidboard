// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Raid

/** Passt die Symbole der Statusleiste an ein Bild am oberen Rand an und stellt sie danach wieder her. */
@Composable
fun StatusBarIcons(dark: Boolean) {
    val window = LocalActivity.current?.window ?: return
    val nightMode = isSystemInDarkTheme()
    DisposableEffect(window, dark, nightMode) {
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.isAppearanceLightStatusBars = dark
        onDispose { controller.isAppearanceLightStatusBars = !nightMode }
    }
}

/** Detailseite: Bild oben, darüber ein Blatt mit runden Ecken. */
@Composable
fun HeroPage(
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    darkStatusIcons: Boolean,
    hero: @Composable BoxScope.() -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) = GutterBox(modifier.fillMaxSize().background(Raid.colors.sheet)) {
    StatusBarIcons(darkStatusIcons)
    // Im Querformat bliebe sonst kein Platz für den Inhalt.
    val windowHeight = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() }
    val heroHeight = (windowHeight * .42f).coerceIn(160.dp, 380.dp)
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Box(Modifier.fillMaxWidth().height(heroHeight + 40.dp), Alignment.Center, content = hero)
        Column(
            Modifier.offset(y = (-40).dp).fillMaxWidth()
                .clip(RoundedCornerShape(topStart = 36.dp, topEnd = 36.dp)).background(Raid.colors.sheet)
                .gutter().padding(top = 28.dp, bottom = 24.dp)
                .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom)),
            Arrangement.spacedBy(24.dp), content = content,
        )
    }
    RoundButton(
        R.drawable.ic_arrow_left, stringResource(R.string.back), onBack,
        Modifier.gutter().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top)).padding(top = 16.dp),
        container = Color.White, content = Ink,
    )
}
