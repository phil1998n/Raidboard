// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import io.github.phil1998n.raidboard.R

val Orange = Color(0xFFFF8C2F)
val Ink = Color(0xFF1C1B1B)
val Danger = Color(0xFFD61F1F)

/** Farben des Entwurfs, die Material nicht unter passendem Namen kennt. */
@Immutable
data class RaidColors(
    val background: Color,
    val card: Color,
    /** Blatt über einem Bild. */
    val sheet: Color,
    val soft: Color,
    val text: Color,
    val muted: Color,
    /** Hauptknopf und sein runder Pfeil. */
    val action: Color,
    val onAction: Color,
    val navigation: Color,
    val track: Color,
    val good: Color,
    val warning: Color,
    val bad: Color,
    val shadow: Color,
)

private val LightRaid = RaidColors(
    background = Color(0xFFF4F3F2), card = Color.White, sheet = Color.White, soft = Color(0xFFEFEDEB),
    text = Ink, muted = Color(0xFF6A6461), action = Ink, onAction = Color.White,
    navigation = Ink, track = Color(0xFFDAD6D3),
    good = Color(0xFF2F7038), warning = Color(0xFF8A4B00), bad = Color(0xFFB81414),
    shadow = Color(0x121C1B1B),
)
private val DarkRaid = RaidColors(
    background = Color(0xFF121111), card = Color(0xFF1F1D1D), sheet = Color(0xFF121111), soft = Color(0xFF2D2A29),
    text = Color(0xFFF6F4F3), muted = Color(0xFFACA5A1), action = Color(0xFFF6F4F3), onAction = Ink,
    navigation = Color(0xFF2D2A29), track = Color(0xFF45403E),
    good = Color(0xFF86CF8C), warning = Color(0xFFFFB36B), bad = Color(0xFFFF8A80),
    shadow = Color.Transparent,
)

private val LocalRaidColors = staticCompositionLocalOf { LightRaid }

object Raid {
    val colors: RaidColors @Composable get() = LocalRaidColors.current
}

@OptIn(ExperimentalTextApi::class)
private fun instrument(weight: Int) = Font(
    R.font.instrument_sans, FontWeight(weight),
    variationSettings = FontVariation.Settings(FontVariation.weight(weight)),
)

private val InstrumentSans = FontFamily(instrument(400), instrument(500), instrument(600))

private fun style(size: Int, line: Int, weight: Int, spacing: TextUnit = 0.em) = TextStyle(
    fontFamily = InstrumentSans, fontSize = size.sp, lineHeight = line.sp,
    fontWeight = FontWeight(weight), letterSpacing = spacing,
)

private val RaidTypography = Typography(
    displayLarge = style(50, 54, 600, (-0.03).em),
    displayMedium = style(42, 46, 600, (-0.03).em),
    displaySmall = style(36, 41, 600, (-0.025).em),
    headlineLarge = style(30, 35, 600, (-0.025).em),
    headlineMedium = style(28, 33, 600, (-0.02).em),
    headlineSmall = style(22, 27, 600, (-0.015).em),
    titleLarge = style(20, 25, 600, (-0.015).em),
    titleMedium = style(17, 22, 600),
    titleSmall = style(15, 20, 600),
    bodyLarge = style(16, 23, 400),
    bodyMedium = style(15, 21, 400),
    bodySmall = style(14, 19, 400),
    labelLarge = style(17, 22, 500),
    labelMedium = style(15, 20, 500),
    labelSmall = style(14, 18, 500),
)

private fun RaidColors.material(dark: Boolean) = (if (dark) darkColorScheme() else lightColorScheme()).copy(
    primary = if (dark) Orange else warning, onPrimary = if (dark) Ink else Color.White,
    primaryContainer = Orange, onPrimaryContainer = Ink,
    background = background, onBackground = text, surface = background, onSurface = text,
    surfaceVariant = soft, onSurfaceVariant = muted, outline = muted, outlineVariant = track,
    surfaceContainerLowest = card, surfaceContainerLow = card, surfaceContainer = card,
    surfaceContainerHigh = card, surfaceContainerHighest = soft,
    inverseSurface = action, inverseOnSurface = onAction, inversePrimary = Orange,
    error = bad, onError = if (dark) Ink else Color.White,
)

@Composable
fun RaidboardTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val colors = if (dark) DarkRaid else LightRaid
    CompositionLocalProvider(LocalRaidColors provides colors) {
        MaterialTheme(
            colorScheme = colors.material(dark),
            typography = RaidTypography,
            shapes = Shapes(
                extraSmall = RoundedCornerShape(16.dp), small = RoundedCornerShape(18.dp),
                medium = RoundedCornerShape(24.dp), large = RoundedCornerShape(28.dp), extraLarge = RoundedCornerShape(36.dp),
            ),
            content = content,
        )
    }
}
