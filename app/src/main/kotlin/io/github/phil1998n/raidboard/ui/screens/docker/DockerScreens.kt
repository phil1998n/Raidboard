// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.docker

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.domain.ServerAction.ContainerAction.Kind
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.Access
import io.github.phil1998n.raidboard.ui.state.ContainerUiState
import io.github.phil1998n.raidboard.ui.state.DockerUiState
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid

private enum class Filter(val label: Int) {
    ALL(R.string.filter_all), RUNNING(R.string.filter_running), STOPPED(R.string.filter_stopped), UPDATES(R.string.filter_updates);

    fun matches(container: Container) = when (this) {
        ALL -> true
        RUNNING -> container.isOn
        STOPPED -> !container.isOn
        UPDATES -> container.updateAvailable == true
    }
}

private val Container.isOn get() = state == ContainerState.RUNNING || state == ContainerState.PAUSED

@Composable
fun DockerScreen(
    state: DockerUiState,
    onOpen: (Container) -> Unit,
    onAction: (ServerAction) -> Unit,
    onRetry: () -> Unit,
    onCheckCertificate: (ApiFailure) -> Unit,
    modifier: Modifier = Modifier,
    onSelecting: (Boolean) -> Unit = {},
) {
    var query by rememberSaveable { mutableStateOf("") }
    var filter by rememberSaveable { mutableStateOf(Filter.ALL) }
    var choosing by remember { mutableStateOf(false) }
    // `null` heißt: Es wird gerade nichts ausgewählt.
    var selection by rememberSaveable(saver = selectionSaver) { mutableStateOf(null) }
    val all = state.containers.data.orEmpty()
    val stats = state.stats.data.takeUnless { state.stats.isStale }
    val shown = all.filter { it.name.contains(query.trim(), ignoreCase = true) && filter.matches(it) }
    val on = shown.filter { it.isOn }
    val measured = stats != null && on.all { it.state != ContainerState.RUNNING || stats[it] != null }
    // Einmal nach CPU sortiert, dann fest: Sonst springen die Zeilen unter dem Finger weg.
    val order = remember(on.map { it.id }.toSet(), measured) {
        on.sortedWith(compareByDescending<Container> { if (measured) stats.get(it)?.cpuPercent ?: -1.0 else 0.0 }.thenBy { it.name.lowercase() }).map { it.id }
    }
    val running = on.sortedBy { order.indexOf(it.id) }
    val stopped = shown.filterNot { it.isOn }.sortedBy { it.name.lowercase() }
    val canControl = state.access.canControl(Area.DOCKER)
    // Verschwindet ein Container oder das Recht dazu, darf er nicht unsichtbar ausgewählt bleiben.
    val chosen = selection?.takeIf { canControl }?.let { ids -> all.filter { it.id in ids } }
    val toggle = { container: Container -> selection = selection.orEmpty().let { if (container.id in it) it - container.id else it + container.id } }
    val row: @Composable (Container, ContainerStats?) -> Unit = { container, usage ->
        ContainerRow(
            container, usage, state.access.isBusy(container), chosen?.contains(container),
            onClick = { if (chosen == null) onOpen(container) else toggle(container) },
            onLongClick = if (canControl && state.access.isReady) ({ toggle(container) }) else null,
        )
    }
    BackHandler(chosen != null) { selection = null }
    // Erst jetzt, damit ein „Abbrechen“ in der Rückfrage die Auswahl nicht verwirft.
    val batchRunning = state.access.isRunning(BATCH)
    LaunchedEffect(batchRunning) { if (batchRunning) selection = null }
    DisposableEffect(chosen != null) {
        onSelecting(chosen != null)
        onDispose { onSelecting(false) }
    }

    Box(modifier.fillMaxSize()) {
        ScreenList(bottomSpace = if (chosen == null) 0.dp else BatchBarSpace) {
            block("header") {
                if (chosen != null) ScreenHeader(
                    pluralStringResource(R.plurals.selected, chosen.size, chosen.size), stringResource(R.string.select_hint),
                ) {
                    RoundButton(R.drawable.ic_x, stringResource(R.string.select_end), { selection = null })
                } else ScreenHeader(
                    stringResource(R.string.nav_docker),
                    when {
                        state.containers.data != null -> stringResource(R.string.containers_running, all.count { it.state == ContainerState.RUNNING }, all.size)
                        state.containers.failure != null -> stringResource(R.string.no_connection)
                        else -> stringResource(R.string.loading)
                    },
                    updatingSince = state.containers.updatingSince,
                ) {
                    if (canControl && all.isNotEmpty()) RoundButton(R.drawable.ic_check, stringResource(R.string.select_several), { selection = emptySet() }, enabled = state.access.isReady)
                }
            }
            if (state.containers.data == null || state.containers.failure != null) block("section") {
                SectionContent(state.containers, onRetry, onCheckCertificate) {}
            }
            if (state.containers.data != null && all.isEmpty()) block("empty") {
                MessageCard(R.drawable.ic_cube, null, stringResource(R.string.no_containers))
            }
            if (all.isNotEmpty()) block("search") { SearchField(query, { query = it }, filter != Filter.ALL) { choosing = true } }
            val updates = all.filter { it.updateAvailable == true }
            if (updates.isNotEmpty() && query.isBlank() && chosen == null) block("updates") {
                UpdatesCard(updates, state.access, onAction)
            }
            if (all.isNotEmpty() && query.isBlank() && canControl && chosen == null) block("checkUpdates") {
                val searching = state.access.isRunning(ServerAction.CheckForUpdates.target)
                SoftButton(
                    stringResource(if (searching) R.string.checking_for_updates else R.string.check_for_updates),
                    { onAction(ServerAction.CheckForUpdates) }, Modifier.fillMaxWidth(), R.drawable.ic_arrow_clockwise,
                    container = Raid.colors.card, enabled = state.access.isReady, busy = searching,
                )
                if (!searching) state.updatesCheckedAt?.let {
                    Muted(stringResource(R.string.updates_checked_at, recentText(it)), Modifier.align(Alignment.CenterHorizontally).padding(top = 8.dp))
                }
            }
            if (all.isNotEmpty() && shown.isEmpty()) block("noMatch") { MessageCard(R.drawable.ic_magnifying_glass, null, stringResource(R.string.no_match)) }
            if (running.isNotEmpty()) {
                block("runningTitle") {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        SectionTitle(stringResource(R.string.section_running), Modifier.weight(1f))
                        if (measured) Muted(stringResource(R.string.by_cpu))
                    }
                }
                items(running, key = { it.id }) { row(it, stats?.get(it)) }
            }
            if (stopped.isNotEmpty()) {
                block("stoppedTitle") { SectionTitle(stringResource(R.string.section_stopped)) }
                items(stopped, key = { it.id }) { row(it, null) }
            }
            block("hint") { AccessHint(state.access, Area.DOCKER) }
        }
        if (chosen != null) BatchBar(
            chosen, !state.access.isEnabled(ServerAction.ContainerBatch(Kind.START, emptyList())), onAction,
            Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom)).padding(bottom = LocalNavigationSpace.current + 10.dp),
        )
    }
    if (choosing) ActionSheet(
        stringResource(R.string.filter),
        Filter.entries.map { option ->
            SheetAction(if (option == filter) R.drawable.ic_check else R.drawable.ic_funnel, stringResource(option.label)) { filter = option }
        },
        { choosing = false },
    )
}

@Composable
private fun SearchField(query: String, onQuery: (String) -> Unit, filtered: Boolean, onFilter: () -> Unit) {
    val label = stringResource(R.string.search_containers)
    val shape = RoundedCornerShape(30.dp)
    Row(
        Modifier.fillMaxWidth().softShadow(shape, Raid.colors.shadow).clip(shape).background(Raid.colors.card)
            .heightIn(min = 60.dp).padding(start = 22.dp, end = 5.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        RaidIcon(R.drawable.ic_magnifying_glass, tint = Raid.colors.muted)
        BasicTextField(
            query, onQuery, Modifier.weight(1f).semantics { contentDescription = label },
            textStyle = MaterialTheme.typography.labelLarge.copy(color = Raid.colors.text), singleLine = true,
            cursorBrush = SolidColor(Orange), keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search, autoCorrectEnabled = false),
        ) { field ->
            Box(Modifier.padding(vertical = 14.dp)) {
                if (query.isEmpty()) Text(label, color = Raid.colors.muted, style = MaterialTheme.typography.labelLarge)
                field()
            }
        }
        RoundButton(
            R.drawable.ic_sliders_horizontal, stringResource(R.string.filter), onFilter, size = 50.dp,
            container = if (filtered) Orange else Raid.colors.action, content = if (filtered) Ink else Raid.colors.onAction,
        )
    }
}

@Composable
private fun UpdatesCard(updates: List<Container>, access: Access, onAction: (ServerAction) -> Unit) = Column(
    Modifier.fillMaxWidth().clip(RoundedCornerShape(32.dp)).background(Orange).padding(20.dp), Arrangement.spacedBy(18.dp),
) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
            Text(pluralStringResource(R.plurals.updates_ready, updates.size, updates.size), color = Ink, style = MaterialTheme.typography.headlineSmall)
            val names = updates.map { it.name }
            Text(
                when (names.size) {
                    1 -> names[0]
                    2 -> stringResource(R.string.two_names, names[0], names[1])
                    else -> stringResource(R.string.more_names, names[0], names[1], names.size - 2)
                },
                color = Color(0xFF3A2110), style = MaterialTheme.typography.labelMedium,
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy((-12).dp)) {
            updates.take(3).forEach {
                BrandLogo(
                    containerBrand(it.name, it.image), it.name, true,
                    Modifier.background(Orange, CircleShape).padding(3.dp), 46.dp, CircleShape,
                )
            }
        }
    }
    if (access.canControl(Area.DOCKER)) {
        val single = updates.singleOrNull()
        val action = single?.let { ServerAction.ContainerAction(it.id, it.name, Kind.UPDATE) } ?: ServerAction.UpdateAllContainers
        val busy = access.isRunning(action.target)
        PillButton(
            stringResource(if (busy) R.string.updates_running else if (single != null) R.string.update_now else R.string.update_all),
            { onAction(action) }, icon = R.drawable.ic_download_simple, colors = Pills.dark, enabled = busy || access.isEnabled(action), busy = busy,
        )
    }
}

@Composable
private fun usageText(stats: ContainerStats): String {
    val cpu = decimalPercentText(stats.cpuPercent)
    return stringResource(R.string.container_usage, cpu, stats.memoryBytes?.let { bytesText(it) } ?: decimalPercentText(stats.memoryPercent))
}

private val selectionSaver = Saver<MutableState<Set<String>?>, ArrayList<String>>(
    save = { state -> state.value?.let(::ArrayList) }, restore = { mutableStateOf(it.toSet()) },
)

private val BATCH = ServerAction.ContainerBatch(Kind.START, emptyList()).target
internal val BatchBarSpace = 100.dp

/** Arbeitet der Server gerade an diesem Container, auch im Rahmen von „Alle aktualisieren“? */
private fun Access.isBusy(container: Container) = isRunning(ServerAction.ContainerAction(container.id, container.name, Kind.START).target) ||
    container.updateAvailable == true && isRunning(ServerAction.UpdateAllContainers.target)

@Composable
private fun ContainerRow(
    container: Container, stats: ContainerStats?, busy: Boolean, chosen: Boolean?, onClick: () -> Unit, onLongClick: (() -> Unit)?,
) = Box(Modifier.gutter()) {
    val on = container.isOn
    val choice = if (chosen == null) Modifier.combinedClickable(
        role = Role.Button, onLongClickLabel = stringResource(R.string.select_several), onLongClick = onLongClick, onClick = onClick,
    ) else Modifier.toggleable(chosen, role = Role.Checkbox) { onClick() }
    IconRow(
        container.name,
        when {
            busy -> stringResource(R.string.action_running)
            container.isUnhealthy -> stringResource(R.string.unhealthy)
            else -> stats?.let { usageText(it) } ?: containerStateText(container)
        },
        Modifier.clip(RoundedCornerShape(20.dp)).then(choice),
        titleColor = if (on) Raid.colors.text else Raid.colors.muted,
        textColor = if (container.isUnhealthy && !busy) Raid.colors.bad else Raid.colors.muted,
        leading = { BrandLogo(containerBrand(container.name, container.image), container.name, on) },
        trailing = {
            when {
                busy -> CircularProgressIndicator(Modifier.size(24.dp), Orange, 3.dp, Raid.colors.soft)
                chosen == true -> IconDisc(R.drawable.ic_check, container = Orange, content = Ink, size = 32.dp)
                chosen == false -> Box(Modifier.size(32.dp).border(2.dp, Raid.colors.muted, CircleShape))
                else -> RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp)
            }
        },
    )
}

/** Schwebt über der Navigation. Ein Knopf ist nur aktiv, wenn er bei mindestens einem gewählten Container etwas bewirkt. */
@Composable
private fun BatchBar(chosen: List<Container>, busy: Boolean, onAction: (ServerAction) -> Unit, modifier: Modifier) = Row(
    modifier.padding(horizontal = 16.dp).widthIn(max = 420.dp).fillMaxWidth().softShadow(RoundedCornerShape(32.dp), Raid.colors.shadow)
        .clip(RoundedCornerShape(32.dp)).background(Raid.colors.card).padding(8.dp),
    Arrangement.SpaceEvenly, Alignment.CenterVertically,
) {
    listOf(
        Triple(R.drawable.ic_play, R.string.start, Kind.START),
        Triple(R.drawable.ic_stop, R.string.stop, Kind.STOP),
        Triple(R.drawable.ic_arrow_clockwise, R.string.restart, Kind.RESTART),
        Triple(R.drawable.ic_download_simple, R.string.update_short, Kind.UPDATE),
    ).forEach { (icon, label, kind) ->
        val batch = ServerAction.ContainerBatch.of(kind, chosen)
        val text = stringResource(label)
        Column(
            Modifier.weight(1f).alpha(if (batch.containers.isEmpty() || busy) .4f else 1f).clip(RoundedCornerShape(24.dp))
                .clickable(batch.containers.isNotEmpty() && !busy, role = Role.Button) { onAction(batch) }.padding(vertical = 8.dp),
            Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally,
        ) {
            RaidIcon(icon)
            Text(text, textAlign = TextAlign.Center, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

class ContainerActions(
    val onAction: (ServerAction) -> Unit,
    val onOpenWebUi: (String) -> Unit,
    val onLog: () -> Unit,
    val onTerminal: (TerminalTarget.Kind) -> Unit,
    val onEdit: () -> Unit,
    val onSignIn: () -> Unit,
    val onBack: () -> Unit,
    val onRetry: () -> Unit,
)

@Composable
fun ContainerScreen(state: ContainerUiState, name: String, actions: ContainerActions, modifier: Modifier = Modifier) {
    val container = state.container
    val brand = containerBrand(name, container?.image.orEmpty())
    HeroPage(
        actions.onBack, modifier, darkStatusIcons = false,
        hero = {
            Box(Modifier.fillMaxSize().background(brand?.color ?: fallbackColor(name)))
            BrandLogo(brand, name, true, Modifier.padding(bottom = 10.dp), 230.dp)
        },
    ) {
        SectionContent(state.containers, actions.onRetry) {
            if (container == null) MessageCard(R.drawable.ic_cube, null, stringResource(R.string.container_gone))
            else ContainerDetails(container, state, actions)
        }
    }
}

@Composable
private fun ContainerDetails(container: Container, state: ContainerUiState, actions: ContainerActions) = Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
    val update = ServerAction.ContainerAction(container.id, container.name, Kind.UPDATE)
    val canControl = state.access.canControl(Area.DOCKER)
    val busy = !state.access.isEnabled(update)
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
            Text(container.name, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(
                containerStateText(container) + if (container.isUnhealthy) ", " + stringResource(R.string.unhealthy) else "",
                color = when {
                    container.isUnhealthy -> Raid.colors.bad
                    container.state == ContainerState.RUNNING -> Raid.colors.good
                    else -> Raid.colors.muted
                },
                style = MaterialTheme.typography.bodyLarge,
            )
        }
        if (container.updateAvailable == true) {
            if (canControl) SoftButton(
                stringResource(R.string.update), { actions.onAction(update) }, icon = R.drawable.ic_download_simple, container = Orange, content = Ink, enabled = !busy,
            ) else Muted(stringResource(R.string.update_available), color = Raid.colors.warning)
        }
    }
    // Bei großer Schrift passen nur zwei Beschriftungen nebeneinander.
    FlowRow(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Arrangement.spacedBy(8.dp), maxItemsInEachRow = if (LocalDensity.current.fontScale > 1.25f) 2 else 4) {
        if (canControl) controls(container.state).forEach { (icon, label, kind) ->
            ControlButton(icon, stringResource(label), !busy, Modifier.weight(1f)) {
                actions.onAction(ServerAction.ContainerAction(container.id, container.name, kind))
            }
        }
        ControlButton(R.drawable.ic_terminal_window, stringResource(R.string.log), true, Modifier.weight(1f), actions.onLog)
    }
    if (container.state == ContainerState.RUNNING) UsageCard(container, state.stats, actions.onSignIn)
    if (container.webUiUrl != null && container.state == ContainerState.RUNNING) {
        PillButton(stringResource(R.string.open_webui), { actions.onOpenWebUi(container.webUiUrl) }, icon = R.drawable.ic_globe)
    }
    if (!state.access.viewOnly && TerminalTarget.CONTAINER_NAME.matches(container.name)) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (container.state == ContainerState.RUNNING) {
                SoftButton(stringResource(R.string.container_shell), { actions.onTerminal(TerminalTarget.Kind.CONTAINER_SHELL) }, icon = R.drawable.ic_terminal_window)
            }
            SoftButton(stringResource(R.string.container_live_log), { actions.onTerminal(TerminalTarget.Kind.CONTAINER_LOG) }, icon = R.drawable.ic_archive)
            SoftButton(stringResource(R.string.container_edit), actions.onEdit, icon = R.drawable.ic_pencil_simple)
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        SectionTitle(stringResource(R.string.details))
        Detail(R.string.image, container.image)
        if (container.ports.isNotEmpty()) Detail(R.string.ports, container.ports.joinToString("\n"))
        Detail(R.string.autostart, stringResource(if (container.autoStart) R.string.yes else R.string.no))
    }
    AccessHint(state.access, Area.DOCKER)
}

private fun controls(state: ContainerState): List<Triple<Int, Int, Kind>> = when (state) {
    ContainerState.RUNNING -> listOf(
        Triple(R.drawable.ic_stop, R.string.stop, Kind.STOP),
        Triple(R.drawable.ic_arrow_clockwise, R.string.restart, Kind.RESTART),
        Triple(R.drawable.ic_pause, R.string.pause, Kind.PAUSE),
    )
    ContainerState.PAUSED -> listOf(
        Triple(R.drawable.ic_play, R.string.resume, Kind.RESUME),
        Triple(R.drawable.ic_stop, R.string.stop, Kind.STOP),
    )
    ContainerState.STOPPED -> listOf(Triple(R.drawable.ic_play, R.string.start, Kind.START))
    ContainerState.UNKNOWN -> emptyList()
}

@Composable
private fun ControlButton(icon: Int, label: String, enabled: Boolean, modifier: Modifier, onClick: () -> Unit) = Column(
    modifier.clip(RoundedCornerShape(12.dp)).clickable(enabled, role = Role.Button, onClick = onClick).padding(vertical = 6.dp),
    Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally,
) {
    IconDisc(icon, size = 60.dp, content = if (enabled) Raid.colors.text else Raid.colors.muted)
    Text(label, textAlign = TextAlign.Center, style = MaterialTheme.typography.labelSmall)
}

@Composable
private fun UsageCard(container: Container, section: Section<ContainerStatsMap>, onSignIn: () -> Unit) {
    val stats = section.data?.get(container)
    // Die Werte treffen Container für Container ein.
    val unknown = if (section.failure == null) "…" else stringResource(R.string.unknown)
    Column(
        Modifier.fillMaxWidth().clip(MaterialTheme.shapes.large).background(Raid.colors.soft).padding(18.dp),
    ) {
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
            Usage(stringResource(R.string.cpu), stats?.let { decimalPercentText(it.cpuPercent) } ?: unknown, Modifier.weight(1f))
            Usage(stringResource(R.string.ram), stats?.let { it.memoryBytes?.let { bytes -> bytesText(bytes) } ?: decimalPercentText(it.memoryPercent) } ?: unknown, Modifier.weight(1f))
        }
        if (section.isStale) Muted(stringResource(R.string.stale_since, seenText(section.updatedAt)), color = Raid.colors.warning)
        section.failure?.let { Muted(it.text(LocalContext.current)) }
        if ((section.failure as? ApiFailure.NoStats)?.signInHelps == true) {
            PillButton(stringResource(R.string.sign_in), onSignIn, Modifier.padding(top = 12.dp), icon = R.drawable.ic_key)
        }
    }
}

@Composable
private fun Usage(label: String, value: String, modifier: Modifier) = Column(modifier) {
    Text(label, color = Raid.colors.muted, style = MaterialTheme.typography.labelMedium)
    Text(value, style = MaterialTheme.typography.headlineMedium)
}

/** Neueste Zeile zuerst, damit der Grund für ein Problem oben steht. */
@Composable
fun LogScreen(
    state: ContainerUiState, name: String, onBack: () -> Unit, onRetry: () -> Unit,
    /** Führt zum vollständigen Log über SSH. */
    onFullLog: (() -> Unit)?, modifier: Modifier = Modifier,
) = ScreenList(modifier, gap = 10.dp) {
    block("header") { SubpageHeader(stringResource(R.string.log_title, name), onBack, Modifier.padding(bottom = 10.dp)) }
    val lines = state.logs.data
    if (lines.isNullOrEmpty() || state.logs.failure != null) block("section") {
        SectionContent(state.logs, onRetry) { if (it.isEmpty()) MessageCard(R.drawable.ic_terminal_window, stringResource(R.string.log_empty), stringResource(R.string.log_empty_reason)) }
    }
    if (!lines.isNullOrEmpty()) block("limits") { Muted(stringResource(R.string.log_limits)) }
    if (onFullLog != null) block("full") {
        SoftButton(stringResource(R.string.container_live_log), onFullLog, Modifier.fillMaxWidth(), R.drawable.ic_archive)
    }
    items(lines.orEmpty().asReversed()) { line ->
        Text(line.message, Modifier.gutter(), fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
    }
}
