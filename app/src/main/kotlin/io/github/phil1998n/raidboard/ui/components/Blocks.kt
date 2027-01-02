// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.dropShadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.shadow.Shadow
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.time.Instant

/** Seitlicher Abstand des Inhalts. Auf breiten Geräten wächst er, damit Zeilen lesbar bleiben. */
val LocalGutter = staticCompositionLocalOf { 20.dp }

/** Platz, den die schwebende Navigation am unteren Rand verdeckt. */
val LocalNavigationSpace = staticCompositionLocalOf { 0.dp }

private val MaxContentWidth = 600.dp

@Composable
fun Modifier.gutter(): Modifier = padding(horizontal = LocalGutter.current)

@Composable
fun GutterBox(modifier: Modifier = Modifier, content: @Composable BoxScope.() -> Unit) {
    BoxWithConstraints(modifier) {
        val gutter = maxOf(20.dp, (maxWidth - MaxContentWidth) / 2)
        CompositionLocalProvider(LocalGutter provides gutter) { content() }
    }
}

/** Grundgerüst der scrollenden Screens. Abschnitte setzen ihren Seitenabstand selbst mit [block] oder [gutter]. */
@Composable
fun ScreenList(modifier: Modifier = Modifier, gap: Dp = 16.dp, bottomSpace: Dp = 0.dp, state: LazyListState = rememberLazyListState(), content: LazyListScope.() -> Unit) {
    val insets = WindowInsets.safeDrawing.asPaddingValues()
    GutterBox(modifier.fillMaxSize()) {
        LazyColumn(
            Modifier.fillMaxSize(), state,
            contentPadding = PaddingValues(
                top = insets.calculateTopPadding() + 16.dp,
                bottom = insets.calculateBottomPadding() + LocalNavigationSpace.current + bottomSpace + 24.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(gap),
            content = content,
        )
    }
}

fun LazyListScope.block(key: Any? = null, content: @Composable ColumnScope.() -> Unit) = item(key) {
    Column(Modifier.fillMaxWidth().gutter(), content = content)
}

@Composable
fun RaidIcon(
    @DrawableRes icon: Int,
    description: String? = null,
    modifier: Modifier = Modifier,
    tint: Color = LocalContentColor.current,
    size: Dp = 24.dp,
) = Icon(painterResource(icon), description, modifier.size(size), tint)

fun Modifier.softShadow(shape: Shape, color: Color): Modifier =
    if (color.alpha == 0f) this else dropShadow(shape, Shadow(radius = 30.dp, color = color, offset = DpOffset(0.dp, 10.dp)))

@Composable
fun RaidCard(
    modifier: Modifier = Modifier,
    padding: Dp = 20.dp,
    gap: Dp = 14.dp,
    shape: Shape = MaterialTheme.shapes.large,
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier
            .softShadow(shape, Raid.colors.shadow)
            .clip(shape)
            .background(Raid.colors.card)
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(padding),
        verticalArrangement = Arrangement.spacedBy(gap),
        content = content,
    )
}

@Composable
fun RoundButton(
    @DrawableRes icon: Int,
    description: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    container: Color = Raid.colors.card,
    content: Color = Raid.colors.text,
    size: Dp = 52.dp,
    iconSize: Dp = 24.dp,
    enabled: Boolean = true,
    dot: Boolean = false,
) {
    Box(
        modifier
            .alpha(if (enabled) 1f else .5f)
            .size(size)
            .clip(CircleShape)
            .background(container)
            .clickable(enabled, role = Role.Button, onClick = onClick)
            .semantics { contentDescription = description },
        Alignment.Center,
    ) {
        RaidIcon(icon, tint = content, size = iconSize)
        if (dot) {
            Box(
                Modifier.align(Alignment.TopEnd).padding(top = 13.dp, end = 14.dp).size(10.dp)
                    .background(container, CircleShape).padding(1.5.dp).background(Orange, CircleShape),
            )
        }
    }
}

/** Runde Fläche mit Symbol, ohne eigene Funktion. */
@Composable
fun IconDisc(
    @DrawableRes icon: Int,
    modifier: Modifier = Modifier,
    container: Color = Raid.colors.soft,
    content: Color = Raid.colors.text,
    size: Dp = 48.dp,
) = Box(modifier.size(size).background(container, CircleShape), Alignment.Center) {
    RaidIcon(icon, tint = content, size = size / 2)
}

class PillColors(val container: Color, val content: Color, val knob: Color, val onKnob: Color)

object Pills {
    val main @Composable get() = Raid.colors.run { PillColors(action, onAction, onAction, action) }
    val orange = PillColors(Orange, Ink, Ink, Color.White)
    val dark = PillColors(Ink, Color.White, Color.White, Ink)
    val glass = PillColors(Color.White.copy(alpha = .2f), Color.White, Color.White, Ink)
    val danger = PillColors(io.github.phil1998n.raidboard.ui.theme.Danger, Color.White, Color.White, io.github.phil1998n.raidboard.ui.theme.Danger)
}

/** Der große Knopf mit runder Fläche am Ende. */
@Composable
fun PillButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    @DrawableRes icon: Int = R.drawable.ic_arrow_right,
    colors: PillColors = Pills.main,
    enabled: Boolean = true,
    busy: Boolean = false,
) {
    Box(
        modifier
            .alpha(if (enabled || busy) 1f else .45f)
            .fillMaxWidth()
            .heightIn(min = 60.dp)
            .clip(RoundedCornerShape(30.dp))
            .background(colors.container)
            .clickable(enabled && !busy, role = Role.Button, onClick = onClick),
        Alignment.Center,
    ) {
        Text(
            text, Modifier.padding(horizontal = 62.dp, vertical = 12.dp),
            color = colors.content, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center,
        )
        Box(
            Modifier.align(Alignment.CenterEnd).padding(end = 5.dp).size(50.dp).background(colors.knob, CircleShape),
            Alignment.Center,
        ) {
            if (busy) CircularProgressIndicator(Modifier.size(22.dp), colors.onKnob, 2.5.dp)
            else RaidIcon(icon, tint = colors.onKnob, size = 22.dp)
        }
    }
}

/** Zweitrangiger Knopf ohne Fläche. */
@Composable
fun QuietButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    color: Color = Raid.colors.text,
    enabled: Boolean = true,
) = Box(
    modifier.fillMaxWidth().heightIn(min = 52.dp).clip(RoundedCornerShape(26.dp))
        .clickable(enabled, role = Role.Button, onClick = onClick).padding(horizontal = 16.dp, vertical = 8.dp),
    Alignment.Center,
) { Text(text, color = color, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) }

/** Dreht sich, solange etwas läuft. Gezeichnet wird nur die Ebene neu, nicht der Inhalt. */
@Composable
private fun Modifier.spinning(): Modifier {
    val angle by rememberInfiniteTransition(label = "spinning")
        .animateFloat(0f, 360f, infiniteRepeatable(tween(900, easing = LinearEasing)), label = "angle")
    return graphicsLayer { rotationZ = angle }
}

/** Kleiner Knopf mit weicher Fläche. */
@Composable
fun SoftButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    @DrawableRes icon: Int? = null,
    container: Color = Raid.colors.soft,
    content: Color = Raid.colors.text,
    enabled: Boolean = true,
    /** Dreht das Symbol und nimmt keine Tipps an, bleibt aber gut lesbar. */
    busy: Boolean = false,
) = Row(
    modifier.alpha(if (enabled || busy) 1f else .5f).heightIn(min = 48.dp).clip(RoundedCornerShape(24.dp)).background(container)
        .clickable(enabled && !busy, role = Role.Button, onClick = onClick).padding(horizontal = 18.dp, vertical = 8.dp),
    Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
) {
    if (icon != null) RaidIcon(icon, modifier = if (busy) Modifier.spinning() else Modifier, tint = content, size = 20.dp)
    Text(text, color = content, style = MaterialTheme.typography.labelMedium)
}

@Composable
fun Tabs(labels: List<String>, selected: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier.horizontalScroll(rememberScrollState()).selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        labels.forEachIndexed { index, label ->
            val active = index == selected
            Box(
                Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(24.dp))
                    .background(if (active) Raid.colors.action else Raid.colors.card)
                    .selectable(active, role = Role.Tab) { onSelect(index) }
                    .padding(horizontal = 20.dp, vertical = 10.dp),
                Alignment.Center,
            ) {
                Text(
                    label, color = if (active) Raid.colors.onAction else Raid.colors.muted,
                    style = MaterialTheme.typography.labelLarge,
                )
            }
        }
    }
}

/** Kopf eines Screens: großer Titel, eine Zeile Zustand, runde Knöpfe. */
@Composable
fun ScreenHeader(
    title: String,
    subtitle: String?,
    modifier: Modifier = Modifier,
    onTitle: (() -> Unit)? = null,
    onTitleLabel: String? = null,
    subtitleColor: Color = Raid.colors.muted,
    /** Ersetzt [subtitle], solange die Seite Werte von früher zeigt. */
    updatingSince: Instant? = null,
    actions: @Composable RowScope.() -> Unit = {},
) = Row(modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
    Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
        Row(
            if (onTitle == null) Modifier
            else Modifier.clip(RoundedCornerShape(12.dp)).clickable(onClickLabel = onTitleLabel, role = Role.Button, onClick = onTitle),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                title, Modifier.weight(1f, fill = false).semantics { heading() },
                style = MaterialTheme.typography.headlineLarge, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            if (onTitle != null) RaidIcon(R.drawable.ic_caret_down, modifier = Modifier.padding(start = 6.dp, top = 4.dp), size = 20.dp)
        }
        if (updatingSince != null) UpdatingNote(updatingSince)
        else if (subtitle != null) Text(subtitle, color = subtitleColor, style = MaterialTheme.typography.bodyLarge)
    }
    actions()
}

/** Kopf der Unterseiten mit Zurück-Knopf. */
@Composable
fun SubpageHeader(title: String, onBack: () -> Unit, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}) =
    Row(modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        RoundButton(R.drawable.ic_arrow_left, stringResource(R.string.back), onBack)
        // Lange Titel rücken erst zusammen, bevor etwas abgeschnitten wird.
        FittingText(title, MaterialTheme.typography.headlineMedium, Modifier.weight(1f).semantics { heading() }, smallest = .55f)
        actions()
    }

@Composable
fun SectionTitle(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier.semantics { heading() }, style = MaterialTheme.typography.titleLarge)

@Composable
fun Muted(text: String, modifier: Modifier = Modifier, color: Color = Raid.colors.muted) =
    Text(text, modifier, color = color, style = MaterialTheme.typography.bodySmall)

/** Zeile aus Symbol, Titel und Erklärung. */
@Composable
fun IconRow(
    title: String,
    text: String?,
    modifier: Modifier = Modifier,
    titleColor: Color = Raid.colors.text,
    textColor: Color = Raid.colors.muted,
    leading: @Composable () -> Unit,
    trailing: @Composable () -> Unit = {},
) = Row(modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
    leading()
    Column(Modifier.weight(1f)) {
        Text(title, color = titleColor, style = MaterialTheme.typography.titleMedium)
        if (text != null) Muted(text, color = textColor)
    }
    trailing()
}

/** Waagerechter Füllstand. */
@Composable
fun Bar(fraction: Float, description: String, modifier: Modifier = Modifier, color: Color = Raid.colors.text, height: Dp = 14.dp) {
    val shape = RoundedCornerShape(height / 2)
    Box(modifier.fillMaxWidth().height(height).clip(shape).background(Raid.colors.soft).semantics { contentDescription = description }) {
        Box(Modifier.fillMaxHeight().fillMaxWidth(fraction.coerceIn(0f, 1f)).background(color, shape))
    }
}

@Composable
fun Fact(label: String, value: String, modifier: Modifier = Modifier, valueColor: Color = Raid.colors.text) = Column(
    modifier.clip(RoundedCornerShape(22.dp)).background(Raid.colors.soft).padding(horizontal = 18.dp, vertical = 14.dp),
    Arrangement.spacedBy(2.dp),
) {
    FittingText(label, MaterialTheme.typography.bodySmall, color = Raid.colors.muted)
    FittingText(value, MaterialTheme.typography.titleMedium, color = valueColor)
}

/** Bleibt auf einer Zeile und wird dafür kleiner, statt mitten im Wort umzubrechen. */
@Composable
fun FittingText(text: String, style: TextStyle, modifier: Modifier = Modifier, color: Color = Color.Unspecified, smallest: Float = .6f) = Text(
    text, modifier, color = color, style = style, maxLines = 1, overflow = TextOverflow.Ellipsis,
    autoSize = TextAutoSize.StepBased(minFontSize = style.fontSize * smallest, maxFontSize = style.fontSize, stepSize = .5.sp),
)

@Composable
fun SwitchRow(title: String, text: String, checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit, modifier: Modifier = Modifier) = Row(
    modifier.fillMaxWidth().toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = onChange),
    Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
) {
    Column(Modifier.weight(1f)) {
        Text(title, style = MaterialTheme.typography.titleMedium)
        Muted(text)
    }
    Switch(
        checked, null, enabled = enabled,
        colors = SwitchDefaults.colors(
            checkedTrackColor = Orange, checkedThumbColor = Ink, checkedBorderColor = Orange,
            uncheckedTrackColor = Raid.colors.soft, uncheckedThumbColor = Raid.colors.muted, uncheckedBorderColor = Raid.colors.muted,
        ),
    )
}

/** Programm-Logo auf seiner Farbe, sonst der Anfangsbuchstabe. */
@Composable
fun BrandLogo(brand: Brand?, name: String, active: Boolean, modifier: Modifier = Modifier, size: Dp = 50.dp, shape: Shape = RoundedCornerShape(17.dp)) {
    val content = if (active) Color.White else Raid.colors.muted
    Box(
        modifier.size(size).background(if (active) brand?.color ?: fallbackColor(name) else Raid.colors.track, shape),
        Alignment.Center,
    ) {
        if (brand != null) RaidIcon(brand.logo, tint = content, size = size * .52f)
        else Text(
            name.firstOrNull(Char::isLetterOrDigit)?.uppercase().orEmpty(), color = content,
            style = if (size > 100.dp) MaterialTheme.typography.displayLarge else MaterialTheme.typography.titleLarge,
        )
    }
}

private val fallbackColors = listOf(0xFF6B5B95, 0xFF2F6F73, 0xFF8A4F2D, 0xFF4A6B3A, 0xFF9A3F55, 0xFF44608C).map { Color(it) }

/** Gleicher Name, gleiche Farbe. */
fun fallbackColor(name: String): Color = fallbackColors[Math.floorMod(name.lowercase().hashCode(), fallbackColors.size)]
