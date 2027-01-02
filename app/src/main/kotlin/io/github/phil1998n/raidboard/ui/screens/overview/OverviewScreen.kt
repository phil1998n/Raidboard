// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.overview

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PageSize
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.data.store.NavigationArea
import io.github.phil1998n.raidboard.data.store.OverviewArea
import io.github.phil1998n.raidboard.domain.*
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.plugin.*
import io.github.phil1998n.raidboard.ui.screens.storage.ForecastCard
import io.github.phil1998n.raidboard.ui.screens.storage.ParityCard
import io.github.phil1998n.raidboard.ui.state.OverviewUiState
import io.github.phil1998n.raidboard.ui.state.ServerSummary
import io.github.phil1998n.raidboard.ui.state.WakeState
import io.github.phil1998n.raidboard.ui.theme.Danger
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.time.Duration
import java.time.Instant
import kotlinx.coroutines.flow.drop

class OverviewActions(
    val onSwitchServer: () -> Unit,
    val onSelectServer: (String) -> Unit,
    val onNotifications: () -> Unit,
    val onSettings: () -> Unit,
    val onStorage: () -> Unit,
    val onDisk: (Disk) -> Unit,
    val onContainers: () -> Unit,
    val onVms: () -> Unit,
    val onRetry: () -> Unit,
    val onCheckCertificate: (ApiFailure) -> Unit,
    val onAction: (ServerAction) -> Unit,
    val onSetUpAccess: (() -> Unit)? = null,
    val onTerminal: () -> Unit,
    val onFiles: () -> Unit,
    val onNetwork: () -> Unit,
    val onWake: () -> Unit,
    val onHistory: () -> Unit = {},
    val onPlans: () -> Unit = {},
)

/** Was die Übersicht in welcher Reihenfolge zeigt. */
class OverviewLayout(val order: List<OverviewArea>, val hidden: Set<OverviewArea>, val hiddenAreas: Set<NavigationArea>)

@Composable
fun OverviewScreen(
    server: Server,
    servers: List<ServerSummary>,
    state: OverviewUiState,
    unreadCount: Int,
    layout: OverviewLayout,
    actions: OverviewActions,
    modifier: Modifier = Modifier,
) {
    ScreenList(modifier) {
        block("header") {
            ScreenHeader(
                server.name, systemLine(state.system), onTitle = actions.onSwitchServer,
                onTitleLabel = stringResource(R.string.switch_server),
                updatingSince = state.updatingSince,
            ) {
                RoundButton(
                    R.drawable.ic_bell,
                    if (unreadCount > 0) pluralStringResource(R.plurals.unread_messages, unreadCount, unreadCount)
                    else stringResource(R.string.notifications),
                    actions.onNotifications, dot = unreadCount > 0,
                )
                RoundButton(R.drawable.ic_gear_six, stringResource(R.string.settings), actions.onSettings)
            }
        }
        // Einmal für den ganzen Server: Fällt alles aus, genügt eine Meldung.
        if (state.system.failure != null) block("failure") {
            SectionContent(state.system, actions.onRetry, actions.onCheckCertificate) {}
        }
        if (state.wake != WakeState.UNAVAILABLE) block("wake") { WakeCard(server.name, state.wake, actions.onWake) }
        layout.order.forEach { area ->
            if (area !in layout.hidden) area(area, server, servers, state, layout.hiddenAreas, actions)
            // Was Aufmerksamkeit braucht, steht hier auch dann, wenn der Teil sonst ausgeblendet ist.
            if (area == OverviewArea.STATUS) attention(state, area in layout.hidden, actions)
        }
    }
}

private fun LazyListScope.area(
    area: OverviewArea, server: Server, servers: List<ServerSummary>, state: OverviewUiState, hiddenAreas: Set<NavigationArea>, actions: OverviewActions,
) {
    when (area) {
        OverviewArea.SERVER -> item("servers") {
            ServerPager(servers.ifEmpty { listOf(ServerSummary(server.id, server.name, true, state.system, state.storage)) }, state, actions)
        }
        OverviewArea.STATUS -> state.storage.data?.takeUnless { state.storage.isStale }?.let { storage ->
            block("status") { StatusRows(storage, actions) }
        }
        OverviewArea.USAGE -> state.system.data?.let { system ->
            block("usage") {
                Row(Modifier.height(IntrinsicSize.Min), Arrangement.spacedBy(12.dp)) {
                    val onHistory = actions.onHistory.takeIf { state.plugin?.isOk(PluginFeature.HISTORY) == true }
                    CpuCard(server.id, state, Modifier.weight(1f).fillMaxHeight(), onHistory)
                    MemoryCard(system, Modifier.weight(1f).fillMaxHeight(), onHistory)
                }
            }
        }
        OverviewArea.PARITY -> state.storage.data?.parity?.takeIf { it.isActive }?.let { parity ->
            block("parity") { ParityCard(parity, onClick = actions.onStorage) }
        }
        OverviewArea.COUNTS -> {
            // Ausgeblendete Bereiche der unteren Leiste bleiben hier erreichbar, solange es dort etwas gibt.
            val showContainers = NavigationArea.DOCKER !in hiddenAreas || !state.containers.data.isNullOrEmpty()
            val showVms = NavigationArea.VMS !in hiddenAreas || !state.vms.data.isNullOrEmpty()
            if ((state.system.data != null || state.system.failure == null) && (showContainers || showVms)) block("counts") {
                Row(Modifier.height(IntrinsicSize.Min), Arrangement.spacedBy(12.dp)) {
                    if (showContainers) CountCard(
                        R.drawable.ic_cube, stringResource(R.string.nav_docker), state.containers, { it.state == ContainerState.RUNNING },
                        actions.onContainers, Modifier.weight(1f).fillMaxHeight(),
                    )
                    if (showVms) CountCard(
                        R.drawable.ic_desktop, stringResource(R.string.nav_vms), state.vms, { it.state == VmState.RUNNING },
                        actions.onVms, Modifier.weight(1f).fillMaxHeight(),
                    )
                }
            }
        }
        OverviewArea.NETWORK -> state.network.data?.takeUnless { state.network.isStale }?.let(::mainInterface)?.let { main ->
            block("network") { NetworkCard(main, actions.onNetwork) }
        }
        OverviewArea.UPS -> {
            state.currentUps?.takeIf { it.state == UpsStatus.State.ONLINE }?.let { block("ups") { UpsCard(it) } }
            val needsSignIn = state.ups.failure.let { it is ApiFailure.SignInRequired || it is ApiFailure.PasswordRejected }
            if (needsSignIn && actions.onSetUpAccess != null) block("upsAccess") { UpsAccessCard(actions.onSetUpAccess) }
        }
        OverviewArea.TEMPERATURES ->
            state.temperatures.data?.takeUnless { state.temperatures.isStale }?.let(::summarize)?.takeIf { it.isNotEmpty() }?.let { readings ->
                block("temperatures") { TemperatureCard(readings) }
            }
        OverviewArea.HARDWARE -> state.plugin?.takeIf { it.hasHardware }?.let { block("hardware") { HardwareCard(it) } }
        OverviewArea.PLANS -> state.plugin?.takeIf { it.isOk(PluginFeature.SCHEDULE) }?.schedule?.let { schedule ->
            schedule.nextPlan?.let { block("plans") { NextPlanCard(schedule, it, actions.onPlans) } }
        }
    }
}

private fun LazyListScope.attention(state: OverviewUiState, statusHidden: Boolean, actions: OverviewActions) {
    val storage = state.storage.data?.takeUnless { state.storage.isStale }
    if (statusHidden && storage != null && storage.hasProblems) block("status") { StatusRows(storage, actions) }
    // Läuft der Server auf Akku, ist das gerade das Wichtigste.
    state.currentUps?.takeIf { it.state != UpsStatus.State.ONLINE }?.let { block("ups") { UpsCard(it) } }
    // Steht nur da, wenn der Platz wirklich knapp wird.
    if (state.forecasts.isNotEmpty()) block("forecast") { ForecastCard(state.forecasts, onClick = actions.onStorage) }
    state.plugin?.brokenPools.orEmpty().forEach { block("pool/${it.name}") { BrokenPoolCard(it) } }
    if (state.storage.failure != null && state.system.failure == null) block("storageFailure") {
        SectionContent(state.storage, actions.onRetry) {}
    }
}

@Composable
private fun WakeCard(serverName: String, wake: WakeState, onWake: () -> Unit) = RaidCard(gap = 20.dp) {
    val busy = wake == WakeState.SENDING || wake == WakeState.WAITING
    IconRow(
        stringResource(if (busy) R.string.wake_waiting else R.string.wake_title),
        when (wake) {
            WakeState.SENDING, WakeState.WAITING -> stringResource(R.string.wake_waiting_text)
            WakeState.NO_HOME_NETWORK -> stringResource(R.string.wake_no_home_network)
            WakeState.NO_ANSWER -> stringResource(R.string.wake_no_answer, serverName)
            WakeState.READY, WakeState.UNAVAILABLE -> stringResource(R.string.wake_text)
        },
        leading = { IconDisc(R.drawable.ic_power) },
    )
    PillButton(stringResource(R.string.wake, serverName), onWake, icon = R.drawable.ic_power, busy = busy)
}

/** Der älteste Stand unter den Werten, die jeder Server liefert. */
private val OverviewUiState.updatingSince: Instant?
    get() = listOf(system, storage, containers, vms).mapNotNull { it.updatingSince }.minOrNull()

private val OverviewUiState.currentUps get() = ups.data?.takeUnless { ups.isStale }

/** Ob [StatusRows] mehr zeigt als eine Entwarnung. Ein gestopptes Array steht schon am Serverbild. */
private val StorageStatus.hasProblems: Boolean
    get() = state == ArrayState.PROBLEM || allDisks.any {
        it.health == DiskHealth.ERROR || it.health == DiskHealth.WARNING || it.heat == Heat.HOT || it.heat == Heat.WARM || (it.errors ?: 0) > 0
    }

@Composable
private fun systemLine(section: Section<SystemStatus>): String {
    val system = section.data
    if (system == null) return stringResource(if (section.failure != null) R.string.no_connection else R.string.connecting)
    val version = system.unraidVersion ?: stringResource(R.string.unknown)
    val booted = system.bootedAt ?: return stringResource(R.string.version_only, version)
    val until = section.updatedAt ?: Instant.now()
    return stringResource(R.string.version_uptime, version, durationText(Duration.between(booted, until)))
}

@Composable
private fun ServerPager(servers: List<ServerSummary>, state: OverviewUiState, actions: OverviewActions) {
    val activeIndex = servers.indexOfFirst { it.active }.coerceAtLeast(0)
    val pager = rememberPagerState(activeIndex) { servers.size }
    val current by rememberUpdatedState(servers)
    val select by rememberUpdatedState(actions.onSelectServer)
    LaunchedEffect(activeIndex) { if (pager.settledPage != activeIndex) pager.animateScrollToPage(activeIndex) }
    LaunchedEffect(pager) {
        snapshotFlow { pager.settledPage }.drop(1).collect { page ->
            current.getOrNull(page)?.takeUnless { it.active }?.let { select(it.serverId) }
        }
    }
    val gutter = LocalGutter.current
    BoxWithConstraints {
        val content = maxWidth - gutter * 2
        HorizontalPager(
            pager,
            pageSize = PageSize.Fixed(if (servers.size > 1) content - 24.dp else content),
            contentPadding = PaddingValues(horizontal = gutter), pageSpacing = 12.dp,
            verticalAlignment = Alignment.CenterVertically,
        ) { page ->
            val server = servers[page]
            val height by animateDpAsState(if (page == pager.currentPage) 382.dp else 346.dp, label = "height")
            ServerCard(server, page, height, state, actions)
        }
    }
}

@Composable
private fun ServerCard(server: ServerSummary, index: Int, height: Dp, state: OverviewUiState, actions: OverviewActions) {
    val storage = server.storage
    val stopped = storage.data?.state == ArrayState.STOPPED
    val label: String
    val value: String
    when {
        storage.data == null && storage.failure == null -> {
            label = server.name
            value = stringResource(R.string.connecting)
        }
        storage.data == null -> {
            label = stringResource(R.string.no_connection)
            value = server.name
        }
        stopped -> {
            label = stringResource(R.string.array)
            value = stringResource(R.string.array_stopped)
        }
        else -> {
            label = if (storage.isStale || storage.outdated && !server.active) stringResource(R.string.last_seen, seenText(storage.updatedAt)) else stringResource(R.string.hero_free)
            value = bytesText(storage.data.freeBytes)
        }
    }
    Box(
        Modifier.fillMaxWidth().heightIn(min = height).height(IntrinsicSize.Max)
            .softShadow(MaterialTheme.shapes.extraLarge, if (Raid.colors.shadow.alpha > 0f) Color(0x33782A0A) else Color.Transparent)
            .clip(MaterialTheme.shapes.extraLarge),
        Alignment.BottomCenter,
    ) {
        Image(
            painterResource(if (index % 2 == 0) R.drawable.hero_server else R.drawable.hero_server_alt), null,
            Modifier.matchParentSize(), contentScale = ContentScale.Crop, alignment = Alignment.TopCenter,
        )
        Box(
            Modifier.fillMaxWidth().height(250.dp).background(
                Brush.verticalGradient(0f to Color(0x00140905), .62f to Color(0xE6140905), 1f to Color(0xE6140905)),
            ),
        )
        // Auch ohne Antwort der API sichtbar: Dann hilft das Terminal am meisten.
        val shortcuts = server.active && !state.access.viewOnly
        if (shortcuts) Column(Modifier.align(Alignment.TopStart).padding(16.dp), Arrangement.spacedBy(10.dp)) {
            RoundButton(
                R.drawable.ic_terminal_window, stringResource(R.string.open_terminal, server.name), actions.onTerminal,
                container = Color.White, content = Ink, size = 56.dp,
            )
            RoundButton(
                R.drawable.ic_folder, stringResource(R.string.open_files, server.name), actions.onFiles,
                container = Color.White, content = Ink, size = 56.dp,
            )
        }
        if (server.active && storage.data != null) ServerMenu(
            server.name, storage.data, state.access, state.powerSupported, actions.onAction, actions.onSetUpAccess,
            Modifier.align(Alignment.TopEnd).padding(16.dp),
        )
        // Mit großer Schrift wächst die Karte, statt dass der Text unter die Knöpfe gerät.
        Column(Modifier.fillMaxWidth().padding(top = if (shortcuts) 132.dp else 0.dp).padding(18.dp), Arrangement.spacedBy(14.dp)) {
            Column(Modifier.padding(horizontal = 6.dp)) {
                Text(label, color = Color(0xFFFFE3CF), style = MaterialTheme.typography.labelMedium)
                Text(
                    value, color = Color.White, maxLines = 2,
                    style = if (storage.data?.freeBytes != null && !stopped) MaterialTheme.typography.displayLarge else MaterialTheme.typography.displaySmall,
                )
            }
            if (server.active) {
                if (storage.data != null) PillButton(stringResource(R.string.hero_open), actions.onStorage, colors = Pills.glass)
            } else PillButton(stringResource(R.string.hero_switch, server.name), { actions.onSelectServer(server.serverId) }, colors = Pills.glass)
        }
    }
}

private class Problem(val title: String, val text: String, val icon: Int, val severe: Boolean, val onClick: () -> Unit)

/** Das Wichtigste zuerst: höchstens drei Probleme, sonst eine klare Entwarnung. */
@Composable
private fun StatusRows(storage: StorageStatus, actions: OverviewActions) {
    val details = stringResource(R.string.see_details)
    val problems = buildList {
        if (storage.state == ArrayState.PROBLEM) {
            add(Problem(stringResource(R.string.array_problem, storage.rawState), details, R.drawable.ic_warning, true, actions.onStorage))
        }
        storage.allDisks.forEach { disk ->
            val name = diskLabel(disk.name)
            val errors = disk.errors ?: 0
            val temperature = disk.temperatureCelsius?.let { "$it °C" }
            val count = errors.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
            val errorText = pluralStringResource(R.plurals.read_error_count, count, count)
            val problem: Triple<String, String, Boolean>? = when {
                disk.health == DiskHealth.ERROR -> Triple(stringResource(R.string.disk_reports_error, name), details, true)
                disk.heat == Heat.HOT -> Triple(stringResource(R.string.disk_hot, name), temperature ?: details, true)
                errors > 0 -> Triple(
                    stringResource(R.string.disk_has_errors, name),
                    if (disk.heat == Heat.WARM) "$errorText, $temperature" else errorText, true,
                )
                disk.heat == Heat.WARM -> Triple(stringResource(R.string.disk_warm, name), temperature ?: details, false)
                disk.health == DiskHealth.WARNING -> Triple(stringResource(R.string.disk_reports_warning, name), details, false)
                else -> null
            }
            problem?.let { (title, text, severe) ->
                val icon = if (disk.heat == Heat.HOT || disk.heat == Heat.WARM && errors == 0L) R.drawable.ic_thermometer else R.drawable.ic_warning
                add(Problem(title, text, icon, severe) { actions.onDisk(disk) })
            }
        }
    }.sortedByDescending { it.severe }.take(3)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        problems.forEach { problem ->
            StatusRow(
                problem.title, problem.text, problem.icon, if (problem.severe) Danger else Orange,
                if (problem.severe) Color.White else Ink, problem.onClick,
            )
        }
        if (problems.isEmpty()) {
            if (storage.state == ArrayState.STOPPED) StatusRow(
                stringResource(R.string.array_is_stopped), stringResource(R.string.array_stopped_text), R.drawable.ic_pause, Orange, Ink, actions.onStorage,
            ) else StatusRow(
                stringResource(R.string.all_good), stringResource(R.string.all_good_text), R.drawable.ic_check, Raid.colors.soft, Raid.colors.good, null,
            )
        }
    }
}

@Composable
private fun StatusRow(title: String, text: String, icon: Int, disc: Color, onDisc: Color, onClick: (() -> Unit)?) =
    RaidCard(padding = 12.dp, shape = RoundedCornerShape(36.dp), onClick = onClick) {
        IconRow(title, text, leading = { IconDisc(icon, container = disc, content = onDisc) }) {
            if (onClick != null) RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp)
        }
    }

private const val HISTORY = 12

@Composable
private fun CpuCard(serverId: String, state: OverviewUiState, modifier: Modifier, onClick: (() -> Unit)?) {
    val percent = state.system.data?.cpuPercent
    // Verlauf nur aus dem, was die App selbst gesehen hat.
    var history by rememberSaveable(serverId) { mutableStateOf(FloatArray(0)) }
    var seen by rememberSaveable(serverId) { mutableStateOf<Long?>(null) }
    val updated = state.system.updatedAt?.toEpochMilli()
    LaunchedEffect(updated) {
        if (percent != null && updated != null && updated != seen) {
            history = (history + percent.toFloat()).takeLast(HISTORY).toFloatArray()
            seen = updated
        }
    }
    val temperature = state.temperatures.data.orEmpty().takeUnless { state.temperatures.isStale }
        ?.filter { it.kind == TemperatureReading.Kind.CPU }?.maxByOrNull { it.celsius }
    ValueCard(stringResource(R.string.cpu), temperature?.let { String.format(currentLocale(), "%.0f °C", it.celsius) }, percentText(percent), modifier, onClick) {
        val description = stringResource(R.string.cpu_history)
        Row(
            Modifier.fillMaxWidth().height(36.dp).semantics { contentDescription = description },
            Arrangement.spacedBy(4.dp), Alignment.Bottom,
        ) {
            repeat(HISTORY) { index ->
                val value = history.getOrNull(index - (HISTORY - history.size))
                Box(
                    Modifier.weight(1f).height(if (value == null) 4.dp else (6f + 30f * (value / 100f).coerceIn(0f, 1f)).dp)
                        .background(if (index == HISTORY - 1 && value != null) Orange else Raid.colors.track, RoundedCornerShape(4.dp)),
                )
            }
        }
    }
}

@Composable
private fun MemoryCard(system: SystemStatus, modifier: Modifier, onClick: (() -> Unit)?) {
    val total = system.memoryTotalBytes
    val used = if (total != null && system.memoryAvailableBytes != null) total - system.memoryAvailableBytes else null
    val fraction = system.memoryPercent?.div(100) ?: if (used != null && total != null && total > 0) used.toDouble() / total else null
    ValueCard(
        stringResource(R.string.ram), total?.let { stringResource(R.string.of_total, bytesText(it)) },
        if (used != null) bytesText(used) else percentText(system.memoryPercent), modifier, onClick,
    ) {
        val filled = fraction?.let { Math.round(it * 10).toInt().coerceIn(0, 10) } ?: 0
        Row(Modifier.clearAndSetSemantics {}, Arrangement.spacedBy(3.dp)) {
            repeat(10) { index ->
                Box(Modifier.weight(1f).height(36.dp).background(if (index < filled) Raid.colors.text else Raid.colors.track, RoundedCornerShape(6.dp)))
            }
        }
    }
}

@Composable
private fun ValueCard(label: String, extra: String?, value: String, modifier: Modifier, onClick: (() -> Unit)?, graphic: @Composable () -> Unit) =
    RaidCard(modifier, padding = 18.dp, gap = 6.dp, onClick = onClick) {
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            Text(label, color = Raid.colors.muted, style = MaterialTheme.typography.labelMedium, maxLines = 1)
            if (extra != null) Text(
                extra, Modifier.weight(1f), color = Raid.colors.muted, style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.End,
            )
        }
        Text(value, style = MaterialTheme.typography.headlineMedium)
        Spacer(Modifier.weight(1f))
        graphic()
    }

@Composable
private fun <T> CountCard(icon: Int, label: String, section: Section<List<T>>, isRunning: (T) -> Boolean, onClick: () -> Unit, modifier: Modifier) =
    RaidCard(modifier, padding = 18.dp, gap = 12.dp, onClick = onClick) {
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            IconDisc(icon, size = 44.dp)
            RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp)
        }
        Column {
            Text(label, style = MaterialTheme.typography.titleMedium)
            val all = section.data
            Muted(
                when {
                    all != null && section.isStale -> stringResource(R.string.last_seen, seenText(section.updatedAt))
                    all != null -> stringResource(R.string.containers_running, all.count(isRunning), all.size)
                    section.failure != null -> stringResource(R.string.unknown)
                    else -> stringResource(R.string.loading)
                },
            )
        }
    }

/** Je Art nur der auffälligste Wert. Laufwerke stehen unter Speicher. */
internal fun summarize(readings: List<TemperatureReading>): List<TemperatureReading> {
    val order = compareBy<TemperatureReading>({ it.level.severity }, { it.celsius })
    val main = listOf(TemperatureReading.Kind.CPU, TemperatureReading.Kind.GPU, TemperatureReading.Kind.BOARD)
        .mapNotNull { kind -> readings.filter { it.kind == kind }.maxWithOrNull(order) }
    // Unbekannte Sensoren nur, wenn der Server sie als auffällig meldet oder es sonst nichts gibt.
    val other = readings.filter { it.kind == TemperatureReading.Kind.OTHER }.maxWithOrNull(order)
    return if (other != null && (other.level.severity > 0 || main.isEmpty())) main + other else main
}

private val TemperatureReading.Level.severity: Int
    get() = when (this) {
        TemperatureReading.Level.CRITICAL -> 2
        TemperatureReading.Level.WARNING -> 1
        else -> 0
    }

@Composable
private fun TemperatureCard(readings: List<TemperatureReading>) = RaidCard {
    SectionTitle(stringResource(R.string.temperatures))
    FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        readings.forEach { reading ->
            val color = when (reading.level) {
                TemperatureReading.Level.WARNING -> Raid.colors.warning
                TemperatureReading.Level.CRITICAL -> Raid.colors.bad
                else -> Raid.colors.text
            }
            val name = when (reading.kind) {
                TemperatureReading.Kind.CPU -> stringResource(R.string.cpu)
                TemperatureReading.Kind.GPU -> stringResource(R.string.temperature_gpu)
                TemperatureReading.Kind.BOARD -> stringResource(R.string.temperature_board)
                else -> reading.name
            }
            Fact(name, String.format(currentLocale(), "%.0f °C", reading.celsius), Modifier.weight(1f), color)
        }
    }
}
