// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.settings

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.store.OverviewArea
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.theme.Raid
import kotlinx.coroutines.launch

class OverviewEditActions(
    val onOrder: (List<OverviewArea>) -> Unit,
    val onVisible: (OverviewArea, Boolean) -> Unit,
    val onReset: () -> Unit,
    val onBack: () -> Unit,
)

@Composable
fun OverviewEditScreen(order: List<OverviewArea>, hidden: Set<OverviewArea>, actions: OverviewEditActions, modifier: Modifier = Modifier) {
    ScreenList(modifier) {
        block("header") { SubpageHeader(stringResource(R.string.overview_edit), actions.onBack) }
        block("hint") { Muted(stringResource(R.string.overview_edit_hint)) }
        block("areas") { SortableAreas(order, hidden, actions) }
        block("reset") {
            QuietButton(stringResource(R.string.overview_reset), actions.onReset, enabled = hidden.isNotEmpty() || order != OverviewArea.entries)
        }
    }
}

private val Gap = 10.dp

/** Bewusst keine Lazy-Liste: Sie würde beim Umsortieren der obersten sichtbaren Zeile mitscrollen. */
@Composable
private fun SortableAreas(saved: List<OverviewArea>, hidden: Set<OverviewArea>, actions: OverviewEditActions) {
    var order by remember(saved) { mutableStateOf(saved) }
    var dragged by remember { mutableStateOf<OverviewArea?>(null) }
    var dragOffset by remember { mutableFloatStateOf(0f) }
    val offsets = remember { OverviewArea.entries.associateWith { Animatable(0f) } }
    val heights = remember { mutableMapOf<OverviewArea, Int>() }
    val gap = with(LocalDensity.current) { Gap.toPx() }
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    val currentActions by rememberUpdatedState(actions)

    /** Tauscht [area] mit dem Nachbarn, der dabei sichtbar an seinen neuen Platz gleitet. Liefert die Strecke von [area]. */
    fun swap(area: OverviewArea, step: Int): Float {
        val index = order.indexOf(area)
        val other = order[index + step]
        order = order.toMutableList().also { it[index] = other; it[index + step] = area }
        val slide = step * ((heights[area] ?: 0) + gap)
        scope.launch {
            offsets.getValue(other).run { snapTo(value + slide); animateTo(0f) }
        }
        return step * ((heights[other] ?: 0) + gap)
    }

    fun drag(area: OverviewArea, by: Float) {
        var target = dragOffset + by
        while (true) {
            val step = if (target > 0) 1 else -1
            val neighbor = order.getOrNull(order.indexOf(area) + step) ?: break
            if (target * step <= ((heights[neighbor] ?: 0) + gap) / 2) break
            target -= swap(area, step)
            haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
        }
        dragOffset = target
    }

    fun drop(area: OverviewArea) {
        scope.launch {
            offsets.getValue(area).snapTo(dragOffset)
            dragged = null
            offsets.getValue(area).animateTo(0f)
        }
        if (order != saved) currentActions.onOrder(order)
    }

    Column(verticalArrangement = Arrangement.spacedBy(Gap)) {
        order.forEachIndexed { index, area ->
            key(area) {
                val title = area.title()
                val move = stringResource(R.string.overview_move, title)
                val up = stringResource(R.string.overview_move_up)
                val down = stringResource(R.string.overview_move_down)
                val scale by animateFloatAsState(if (dragged == area) 1.03f else 1f, label = "scale")
                RaidCard(
                    Modifier.zIndex(if (dragged == area) 1f else 0f)
                        .onSizeChanged { heights[area] = it.height }
                        .graphicsLayer {
                            translationY = if (dragged == area) dragOffset else offsets.getValue(area).value
                            scaleX = scale
                            scaleY = scale
                        },
                    padding = 0.dp,
                ) {
                    Row(Modifier.padding(end = 18.dp, top = 12.dp, bottom = 12.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
                        Box(
                            Modifier.size(width = 52.dp, height = 56.dp)
                                .pointerInput(area, saved) {
                                    detectDragGestures(
                                        onDragStart = {
                                            dragOffset = 0f
                                            dragged = area
                                            haptics.performHapticFeedback(HapticFeedbackType.GestureThresholdActivate)
                                        },
                                        onDragEnd = { drop(area) },
                                        onDragCancel = { drop(area) },
                                    ) { change, amount ->
                                        change.consume()
                                        drag(area, amount.y)
                                    }
                                }
                                // Ziehen geht mit TalkBack nicht, dort gibt es die beiden Aktionen.
                                .semantics {
                                    contentDescription = move
                                    customActions = listOfNotNull(
                                        CustomAccessibilityAction(up) { swap(area, -1); currentActions.onOrder(order); true }.takeIf { index > 0 },
                                        CustomAccessibilityAction(down) { swap(area, 1); currentActions.onOrder(order); true }.takeIf { index < order.lastIndex },
                                    )
                                },
                            Alignment.Center,
                        ) { RaidIcon(R.drawable.ic_dots_six_vertical, tint = Raid.colors.muted) }
                        // Terminal, Neustart und Array hängen am Serverbild, deshalb lässt es sich nur verschieben.
                        if (area == OverviewArea.SERVER) Column(Modifier.weight(1f)) {
                            Text(title, style = MaterialTheme.typography.titleMedium)
                            Muted(area.text())
                        } else SwitchRow(title, area.text(), area !in hidden, true, { actions.onVisible(area, it) }, Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

@Composable
private fun OverviewArea.title() = stringResource(
    when (this) {
        OverviewArea.SERVER -> R.string.overview_server
        OverviewArea.STATUS -> R.string.overview_status
        OverviewArea.USAGE -> R.string.overview_usage
        OverviewArea.PARITY -> R.string.parity_check
        OverviewArea.COUNTS -> R.string.overview_counts
        OverviewArea.NETWORK -> R.string.network
        OverviewArea.UPS -> R.string.ups
        OverviewArea.TEMPERATURES -> R.string.temperatures
        OverviewArea.HARDWARE -> R.string.overview_hardware
        OverviewArea.PLANS -> R.string.plans
    },
)

@Composable
private fun OverviewArea.text() = stringResource(
    when (this) {
        OverviewArea.SERVER -> R.string.overview_server_text
        OverviewArea.STATUS -> R.string.overview_status_text
        OverviewArea.USAGE -> R.string.overview_usage_text
        OverviewArea.PARITY -> R.string.overview_parity_text
        OverviewArea.COUNTS -> R.string.overview_counts_text
        OverviewArea.NETWORK -> R.string.overview_network_text
        OverviewArea.UPS -> R.string.overview_ups_text
        OverviewArea.TEMPERATURES -> R.string.overview_temperatures_text
        OverviewArea.HARDWARE -> R.string.overview_hardware_text
        OverviewArea.PLANS -> R.string.overview_plans_text
    },
)
