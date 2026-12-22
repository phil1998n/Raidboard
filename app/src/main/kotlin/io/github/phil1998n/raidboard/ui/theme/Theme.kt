package io.github.phil1998n.raidboard.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

private val Orange = Color(0xFFFF8C2F)
private val Ink = Color(0xFF1C1B1B)

// Vorläufig. Die endgültige Gestaltung kommt aus dem Designentwurf.
private val Dark = darkColorScheme(
    primary = Orange, onPrimary = Ink, primaryContainer = Color(0xFF4A2A10), onPrimaryContainer = Color(0xFFFFDCC2),
    background = Ink, onBackground = Color(0xFFF2F2F2), surface = Ink, onSurface = Color(0xFFF2F2F2),
)
private val Light = lightColorScheme(
    primary = Color(0xFF9A4600), onPrimary = Color.White, primaryContainer = Color(0xFFFFDCC2), onPrimaryContainer = Color(0xFF331200),
    background = Color.White, onBackground = Ink, surface = Color.White, onSurface = Ink,
)

@Composable
fun RaidboardTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (dark) Dark else Light, content = content)
}
