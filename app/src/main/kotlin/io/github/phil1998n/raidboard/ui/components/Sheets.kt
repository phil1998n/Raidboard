// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import androidx.annotation.DrawableRes
import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.ui.theme.Danger
import io.github.phil1998n.raidboard.ui.theme.Raid
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

/** Schließt das Blatt mit Animation und führt danach die übergebene Aktion aus. */
typealias CloseSheet = (then: () -> Unit) -> Unit

/** Blatt, das mit Abstand zum Rand am unteren Ende schwebt. Es bleibt unter der Statusleiste und über der Tastatur, was nicht passt, lässt sich scrollen. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FloatingSheet(onDismiss: () -> Unit, content: @Composable ColumnScope.(close: CloseSheet) -> Unit) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    ModalBottomSheet(
        onDismiss, sheetState = state, shape = RectangleShape, containerColor = Color.Transparent,
        contentColor = Raid.colors.text, dragHandle = null, scrimColor = Color(0x990C0A0A),
    ) {
        Column(
            Modifier.padding(10.dp).fillMaxWidth().clip(MaterialTheme.shapes.extraLarge)
                .background(Raid.colors.card).verticalScroll(rememberScrollState())
                .padding(start = 20.dp, top = 28.dp, end = 20.dp, bottom = 14.dp),
            verticalArrangement = Arrangement.spacedBy(22.dp),
        ) {
            content { then -> scope.launch { state.hide() }.invokeOnCompletion { then() } }
        }
    }
}

@Composable
fun SheetTitle(title: String, text: String? = null) = Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
    Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineMedium)
    if (text != null) Text(text, color = Raid.colors.muted, style = MaterialTheme.typography.bodyLarge)
}

class SheetAction(@param:DrawableRes val icon: Int, val text: String, val danger: Boolean = false, val onClick: () -> Unit)

/** Blatt mit einer Liste von Aktionen. */
@Composable
fun ActionSheet(title: String, actions: List<SheetAction>, onDismiss: () -> Unit) = FloatingSheet(onDismiss) { close ->
    SheetTitle(title)
    Column {
        actions.forEach { action ->
            IconRow(
                action.text, null,
                Modifier.clip(RoundedCornerShape(24.dp))
                    .clickable(role = Role.Button) { close { onDismiss(); action.onClick() } }.padding(vertical = 8.dp),
                titleColor = if (action.danger) Raid.colors.bad else Raid.colors.text,
                leading = { IconDisc(action.icon, content = if (action.danger) Raid.colors.bad else Raid.colors.text) },
            )
        }
    }
}

/** Bestätigung durch Schieben. Bedienungshilfen lösen sie über die Klick-Aktion aus. */
@Composable
fun SlideToConfirm(text: String, enabled: Boolean, onConfirm: () -> Unit, modifier: Modifier = Modifier) {
    val scope = rememberCoroutineScope()
    val offset = remember { Animatable(0f) }
    val confirm by rememberUpdatedState(onConfirm)
    BoxWithConstraints(
        modifier.fillMaxWidth().heightIn(min = 68.dp).clip(RoundedCornerShape(34.dp)).background(Raid.colors.soft)
            .clearAndSetSemantics {
                role = Role.Button
                contentDescription = text
                if (enabled) onClick { confirm(); true } else disabled()
            },
        Alignment.CenterStart,
    ) {
        val end = with(LocalDensity.current) { (maxWidth - 68.dp).toPx() }
        val drag = rememberDraggableState { delta -> scope.launch { offset.snapTo((offset.value + delta).coerceIn(0f, end)) } }
        Text(
            text, Modifier.fillMaxWidth().padding(start = 66.dp, top = 8.dp, end = 20.dp, bottom = 8.dp).alpha(1f - (offset.value / end).coerceIn(0f, 1f)),
            style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center,
        )
        Box(
            Modifier.offset { IntOffset(offset.value.roundToInt(), 0) }.padding(6.dp).size(56.dp)
                .background(if (enabled) Danger else Raid.colors.track, CircleShape)
                .draggable(drag, Orientation.Horizontal, enabled, onDragStopped = {
                    if (offset.value >= end * .9f) confirm() else offset.animateTo(0f)
                }),
            Alignment.Center,
        ) {
            if (enabled) RaidIcon(R.drawable.ic_arrow_right, tint = Color.White)
            else CircularProgressIndicator(Modifier.size(24.dp), Raid.colors.muted, 2.5.dp)
        }
    }
}
