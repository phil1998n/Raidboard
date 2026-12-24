// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.plugin

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.TimeInput
import androidx.compose.material3.TimeInputDefaults
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.Plan
import io.github.phil1998n.raidboard.domain.PlanAction
import io.github.phil1998n.raidboard.domain.Schedule
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.state.PluginWork
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.security.SecureRandom
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.format.TextStyle

class PlanActions(
    val onSave: (Plan) -> Unit,
    val onRemove: (Plan) -> Unit,
    val onEnable: (Plan, Boolean) -> Unit,
    val onSkip: (Plan, Boolean) -> Unit,
    val onBack: () -> Unit,
)

internal val Schedule.nextPlan: Plan? get() = plans.filter { it.next != null && !it.skipped }.minByOrNull { it.next!! }

@Composable
internal fun planTitle(plan: Plan): String = when (plan.action) {
    PlanAction.START -> stringResource(R.string.plan_start, plan.target)
    PlanAction.STOP -> stringResource(R.string.plan_stop, plan.target)
    PlanAction.RESTART -> stringResource(R.string.plan_restart, plan.target)
    PlanAction.REBOOT -> stringResource(R.string.plan_reboot)
    PlanAction.SHUT_DOWN -> stringResource(R.string.plan_shut_down)
}

@Composable
private fun timeText(time: LocalTime) = time.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(currentLocale()))

@Composable
private fun dayText(date: LocalDate, zone: ZoneId): String {
    val today = LocalDate.now(zone)
    return when (date) {
        today -> stringResource(R.string.today)
        today.plusDays(1) -> stringResource(R.string.tomorrow)
        else -> date.format(DateTimeFormatter.ofPattern("EEE d. MMM", currentLocale()))
    }
}

/** Nach der Uhr des Servers, wie auch der Plan selbst. */
@Composable
internal fun momentText(at: Instant?, zone: ZoneId): String {
    val local = (at ?: return stringResource(R.string.unknown)).atZone(zone)
    return dayText(local.toLocalDate(), zone) + ", " + timeText(local.toLocalTime())
}

@Composable
private fun repeatText(plan: Plan, zone: ZoneId): String {
    val time = timeText(plan.time)
    val date = plan.date
    if (date != null) return stringResource(R.string.plan_once, dayText(date, zone), time)
    if (plan.days.size == 7) return stringResource(R.string.plan_daily, time)
    val locale = currentLocale()
    return stringResource(R.string.plan_weekly, plan.days.sorted().joinToString(", ") { it.getDisplayName(TextStyle.SHORT, locale) }, time)
}

@Composable
fun PlansScreen(schedule: Schedule?, containers: List<String>, viewOnly: Boolean, busy: PluginWork?, actions: PlanActions) {
    var editing by remember { mutableStateOf<Plan?>(null) }
    var adding by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf<Plan?>(null) }
    ScreenList {
        block("header") { SubpageHeader(stringResource(R.string.plans), actions.onBack) }
        if (schedule == null) {
            block("off") { MessageCard(R.drawable.ic_calendar, null, stringResource(R.string.plans_off)) }
            return@ScreenList
        }
        block("intro") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Muted(stringResource(R.string.plans_intro))
                if (schedule.zone.rules != ZoneId.systemDefault().rules) Muted(stringResource(R.string.plans_zone, schedule.zone.id))
            }
        }
        if (schedule.plans.isEmpty()) block("empty") { MessageCard(R.drawable.ic_calendar, null, stringResource(R.string.plans_empty)) }
        schedule.plans.sortedWith(compareBy(nullsLast()) { it.next }).forEach { plan ->
            block(plan.id) { PlanCard(plan, schedule.zone, viewOnly, busy, actions, { editing = plan }) { removing = plan } }
        }
        block("add") {
            when {
                viewOnly -> Muted(stringResource(R.string.hint_view_only))
                schedule.plans.size >= Plan.MAX -> Muted(stringResource(R.string.plugin_reason_too_many_plans))
                else -> PillButton(stringResource(R.string.plan_add), { adding = true }, icon = R.drawable.ic_plus, enabled = busy == null, busy = busy == PluginWork.NEW_PLAN)
            }
        }
    }
    val zone = schedule?.zone ?: return
    if (adding) PlanSheet(null, zone, containers, actions.onSave) { adding = false }
    editing?.let { plan -> PlanSheet(plan, zone, containers, actions.onSave) { editing = null } }
    removing?.let { plan ->
        ConfirmSheet(
            stringResource(R.string.plan_remove_title), planTitle(plan) + ", " + repeatText(plan, zone), stringResource(R.string.plan_remove),
            onConfirm = { removing = null; actions.onRemove(plan) }, onDismiss = { removing = null }, icon = R.drawable.ic_trash, danger = true,
        )
    }
}

@Composable
private fun PlanCard(plan: Plan, zone: ZoneId, viewOnly: Boolean, busy: PluginWork?, actions: PlanActions, onEdit: () -> Unit, onRemove: () -> Unit) = RaidCard(gap = 14.dp) {
    val free = !viewOnly && busy == null
    val over = plan.isOver(zone, Instant.now())
    SwitchRow(planTitle(plan), repeatText(plan, zone), plan.enabled, free && !over, { actions.onEnable(plan, it) })
    if (plan.next != null) Muted(
        stringResource(if (plan.skipped) R.string.plan_skipped else R.string.plan_next, momentText(plan.next, zone)),
        color = if (plan.skipped) Raid.colors.warning else Raid.colors.text,
    )
    plan.last?.let { LastRun(it, zone) }
    if (viewOnly) return@RaidCard
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (plan.next != null) SoftButton(
            stringResource(if (plan.skipped) R.string.plan_unskip else R.string.plan_skip), { actions.onSkip(plan, !plan.skipped) }, Modifier.fillMaxWidth(),
            if (plan.skipped) R.drawable.ic_arrow_clockwise else R.drawable.ic_pause, enabled = free, busy = busy == PluginWork(plan.id),
        )
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp)) {
            SoftButton(stringResource(R.string.plan_edit), onEdit, Modifier.weight(1f), R.drawable.ic_pencil_simple, enabled = free)
            SoftButton(stringResource(R.string.plan_remove), onRemove, Modifier.weight(1f), R.drawable.ic_trash, enabled = free, content = Raid.colors.bad)
        }
    }
}

@Composable
private fun LastRun(last: Plan.Outcome, zone: ZoneId) {
    val text = stringResource(
        when (last.result) {
            Plan.Result.DONE -> R.string.plan_last_done
            Plan.Result.SKIPPED -> R.string.plan_last_skipped
            Plan.Result.FAILED -> R.string.plan_last_failed
        },
        momentText(last.time, zone),
    )
    val reason = last.reason?.let(::pluginReason)?.let { stringResource(it) }
    Muted(listOfNotNull(text, reason).joinToString(" "), color = if (last.result == Plan.Result.FAILED) Raid.colors.bad else Raid.colors.muted)
}

@Composable
internal fun ChoiceChip(text: String, selected: Boolean, onClick: () -> Unit) =
    Chip(text, selected, Modifier.clip(RoundedCornerShape(24.dp)).selectable(selected, role = Role.RadioButton, onClick = onClick))

@Composable
private fun Chip(text: String, selected: Boolean, modifier: Modifier) = Box(
    modifier.background(if (selected) Raid.colors.action else Raid.colors.soft).heightIn(min = 48.dp).widthIn(min = 48.dp).padding(horizontal = 14.dp),
    Alignment.Center,
) {
    Text(text, color = if (selected) Raid.colors.onAction else Raid.colors.text, style = MaterialTheme.typography.labelMedium, maxLines = 1)
}

/** So weit im Voraus bietet die App einmalige Termine an. */
private const val DAYS_AHEAD = 14L

/** Ab mehr Containern schrumpft die Liste nach der Auswahl, damit Tag und Uhrzeit nicht weit unten liegen. */
private const val FEW_CONTAINERS = 6

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PlanSheet(old: Plan?, zone: ZoneId, containers: List<String>, onSave: (Plan) -> Unit, onDismiss: () -> Unit) = FloatingSheet(onDismiss) { close ->
    val today = remember { LocalDate.now(zone) }
    var action by remember { mutableStateOf(old?.action ?: PlanAction.RESTART) }
    var target by remember { mutableStateOf(old?.target.orEmpty()) }
    var choosing by remember { mutableStateOf(false) }
    var once by remember { mutableStateOf(old?.date != null) }
    var days by remember { mutableStateOf(old?.days.orEmpty().ifEmpty { setOf(today.dayOfWeek) }) }
    var date by remember { mutableStateOf(old?.date?.takeIf { it >= today } ?: today) }
    val time = rememberTimePickerState(old?.time?.hour ?: 4, old?.time?.minute ?: 0)

    SheetTitle(stringResource(if (old == null) R.string.plan_add else R.string.plan_edit), stringResource(if (action.concernsServer) R.string.plan_sheet_text_server else R.string.plan_sheet_text))
    Choices(R.string.plan_what) { PlanAction.entries.forEach { ChoiceChip(stringResource(it.label), it == action) { action = it } } }
    val known = (containers + listOfNotNull(target.takeIf(String::isNotEmpty))).distinct().sortedBy(String::lowercase)
    when {
        action.concernsServer -> Muted(stringResource(R.string.plan_server_hint))
        known.isEmpty() -> Muted(stringResource(R.string.plan_no_containers))
        else -> Choices(R.string.plan_container) {
            val brief = !choosing && target.isNotEmpty() && known.size > FEW_CONTAINERS
            (if (brief) listOf(target) else known).forEach { ChoiceChip(it, it == target) { target = it; choosing = false } }
            if (brief) SoftButton(stringResource(R.string.plan_other_container), { choosing = true })
        }
    }
    Tabs(listOf(stringResource(R.string.plan_repeated), stringResource(R.string.plan_single)), if (once) 1 else 0, { once = it == 1 })
    if (once) Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
        ((0..DAYS_AHEAD).map(today::plusDays) + date).distinct().sorted().forEach { day -> ChoiceChip(dayText(day, zone), day == date) { date = day } }
    } else Choices(null) {
        val locale = currentLocale()
        DayOfWeek.entries.forEach { day ->
            val on = day in days
            val toggle = Modifier.clip(RoundedCornerShape(24.dp)).toggleable(on, role = Role.Checkbox) { days = if (it) days + day else days - day }
            Chip(day.getDisplayName(TextStyle.SHORT, locale), on, toggle)
        }
    }
    TimeInput(
        time, Modifier.fillMaxWidth().wrapContentWidth(),
        colors = TimeInputDefaults.colors(
            periodSelectorSelectedContainerColor = Raid.colors.action, periodSelectorSelectedContentColor = Raid.colors.onAction,
            periodSelectorContentColor = Raid.colors.text, periodSelectorBorderColor = Raid.colors.track,
            timeTextFieldColors = TextFieldDefaults.colors(
                focusedContainerColor = Raid.colors.soft, unfocusedContainerColor = Raid.colors.soft, errorContainerColor = Raid.colors.soft,
                focusedTextColor = Raid.colors.text, unfocusedTextColor = Raid.colors.text, cursorColor = Orange,
                focusedIndicatorColor = Orange, unfocusedIndicatorColor = Color.Transparent,
            ),
        ),
    )
    val save = {
        val plan = Plan(
            old?.id ?: newPlanId(), action, if (action.concernsServer) "" else target, LocalTime.of(time.hour, time.minute),
            if (once) emptySet() else days, date.takeIf { once },
            // Abgeschaltet bleibt abgeschaltet. Nur wer einem abgelaufenen Termin einen neuen Tag gibt, will ihn wieder haben.
            enabled = old == null || old.enabled || old.isOver(zone, Instant.now()),
        )
        close { onDismiss(); onSave(plan) }
    }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        PillButton(
            stringResource(R.string.save), save, icon = R.drawable.ic_check,
            enabled = (action.concernsServer || target.isNotEmpty()) && (once || days.isNotEmpty()),
        )
        QuietButton(stringResource(R.string.cancel), { close(onDismiss) })
    }
}

@Composable
private fun Choices(title: Int?, content: @Composable () -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
    if (title != null) Text(stringResource(title), style = MaterialTheme.typography.titleSmall)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { content() }
}

private val PlanAction.label: Int
    get() = when (this) {
        PlanAction.START -> R.string.plan_label_start
        PlanAction.STOP -> R.string.plan_label_stop
        PlanAction.RESTART -> R.string.plan_label_restart
        PlanAction.REBOOT -> R.string.plan_reboot
        PlanAction.SHUT_DOWN -> R.string.plan_shut_down
    }

private fun newPlanId() = ByteArray(8).also(SecureRandom()::nextBytes).joinToString("") { "%02x".format(it) }

/** Auf der Übersicht nur, wenn etwas ansteht. */
@Composable
internal fun NextPlanCard(schedule: Schedule, plan: Plan, onClick: () -> Unit) = RaidCard(onClick = onClick) {
    IconRow(
        planTitle(plan), momentText(plan.next, schedule.zone), leading = { IconDisc(R.drawable.ic_calendar) },
        trailing = { RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp) },
    )
}
