// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.navigation

import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavGraphBuilder
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.domain.HistorySpan
import io.github.phil1998n.raidboard.domain.PluginCommand
import io.github.phil1998n.raidboard.push.PushData
import io.github.phil1998n.raidboard.ui.components.text
import io.github.phil1998n.raidboard.ui.screens.admin.AdminPages
import io.github.phil1998n.raidboard.ui.screens.admin.SignInSheet
import io.github.phil1998n.raidboard.ui.screens.plugin.*
import io.github.phil1998n.raidboard.ui.state.PluginViewModel
import io.github.phil1998n.raidboard.ui.state.PluginWork
import io.github.phil1998n.raidboard.ui.state.readyStatus
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.serialization.Serializable

@Serializable data object PluginRoute
@Serializable data object HistoryRoute
@Serializable data object PlansRoute

/** Was das freiwillige Plugin auf dem Server dazugibt. */
fun NavGraphBuilder.pluginScreens(context: AdminContext) {
    page<PluginRoute> { ForConnection(context) { connection -> Plugin(context, connection) } }
    page<PlansRoute> { ForConnection(context) { connection -> Plans(context, connection) } }
    page<HistoryRoute> {
        ForConnection(context) {
            var span by rememberSaveable { mutableStateOf(HistorySpan.DAY) }
            val flow = remember(span) { context.viewModel.history(span) }
            // Mit jedem Zeitraum neu, sonst stünden kurz die alten Werte unter der neuen Überschrift.
            val section = key(span) { flow.collectAsStateWithLifecycle(Section()).value }
            HistoryScreen(span, { span = it }, section, leave(context.nav), context.viewModel::refresh, context.onCheckCertificate)
        }
    }
}

/** Führt Änderungen aus, zeigt ihr Ergebnis und fragt bei Bedarf nach dem root-Passwort. */
@Composable
private fun changes(context: AdminContext, connection: ServerConnection): PluginViewModel {
    val viewModel = viewModel(key = "plugin") { PluginViewModel(connection, context.container.push, context.viewModel::refresh) }
    val resources = LocalResources.current
    val android = LocalContext.current
    LaunchedEffect(viewModel) {
        viewModel.results.collect { result ->
            context.showMessage(
                when {
                    result.failure != null -> result.failure.text(android)
                    result.work != PluginWork.TEST -> resources.getString(R.string.action_done)
                    result.answer?.outcome == "sent" -> resources.getString(R.string.push_test_sent)
                    else -> resources.getString(R.string.push_test_failed, result.answer?.status ?: 0)
                },
            )
        }
    }
    if (viewModel.signIn.collectAsStateWithLifecycle().value) {
        SignInSheet(connection.server.name, connection.web, context.platform::protectScreen, viewModel::retry, viewModel::cancelSignIn)
    }
    return viewModel
}

@Composable
private fun Plugin(context: AdminContext, connection: ServerConnection) {
    val changes = changes(context, connection)
    val section by context.viewModel.plugin.collectAsStateWithLifecycle()
    val busy by changes.busy.collectAsStateWithLifecycle()
    val app by context.viewModel.app.collectAsStateWithLifecycle()
    val push by remember { context.container.push?.data ?: MutableStateFlow(PushData()) }.collectAsStateWithLifecycle()
    val platform = context.platform
    var allowed by remember { mutableStateOf(platform.notificationsAllowed) }
    LifecycleResumeEffect(Unit) {
        allowed = platform.notificationsAllowed
        onPauseOrDispose {}
    }
    val nav = context.nav
    val open = openPage(nav)
    val projectUrl = stringResource(R.string.plugin_url)
    PluginScreen(
        section, push?.servers?.get(connection.server.id), allowed, app?.viewOnly != false, busy,
        PluginActions(
            onConnect = { level ->
                platform.askForNotifications {
                    allowed = platform.notificationsAllowed
                    changes.connectPush(level)
                }
            },
            onDisconnect = changes::disconnectPush,
            onTest = changes::testPush,
            onSwitch = { feature, on -> changes.run(PluginCommand.Switch(feature, on), PluginWork(feature.key)) },
            onHistory = { nav.navigate(HistoryRoute) },
            onPlans = { nav.navigate(PlansRoute) },
            onUnraidNotifications = { open(AdminPages.notifications) },
            onUnraidPlugins = { open(AdminPages.plugins) },
            onProject = { platform.openWebPage(projectUrl) },
            onRetry = context.viewModel::refresh,
            onCheckCertificate = context.onCheckCertificate,
            onBack = leave(nav),
        ),
    )
}

@Composable
private fun Plans(context: AdminContext, connection: ServerConnection) {
    val changes = changes(context, connection)
    val section by context.viewModel.plugin.collectAsStateWithLifecycle()
    val busy by changes.busy.collectAsStateWithLifecycle()
    val app by context.viewModel.app.collectAsStateWithLifecycle()
    val docker by context.viewModel.docker.collectAsStateWithLifecycle()
    PlansScreen(
        section.readyStatus?.schedule, docker.containers.data.orEmpty().map { it.name }, app?.viewOnly != false, busy,
        PlanActions(
            onSave = { plan -> changes.run(PluginCommand.SavePlan(plan), PluginWork.NEW_PLAN) },
            onRemove = { changes.run(PluginCommand.RemovePlan(it.id), PluginWork(it.id)) },
            onEnable = { plan, on -> changes.run(PluginCommand.EnablePlan(plan.id, on), PluginWork(plan.id)) },
            onSkip = { plan, skip -> changes.run(PluginCommand.SkipPlan(plan.id, skip), PluginWork(plan.id)) },
            onBack = leave(context.nav),
        ),
    )
}
