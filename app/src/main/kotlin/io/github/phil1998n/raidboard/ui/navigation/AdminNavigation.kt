// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.navigation

import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.dropUnlessResumed
import androidx.lifecycle.viewmodel.compose.LocalViewModelStoreOwner
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavController
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.toRoute
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.attempt
import io.github.phil1998n.raidboard.data.failureOrNull
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Disk
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.TerminalTarget
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.admin.*
import io.github.phil1998n.raidboard.ui.screens.storage.canSpin
import io.github.phil1998n.raidboard.ui.state.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

@Serializable data object AdminRoute
@Serializable data object AdminSharesRoute
@Serializable data object AdminSettingsRoute
@Serializable data object AdminToolsRoute
/** [name] fehlt bei einer neuen Freigabe. */
@Serializable data class ShareRoute(val name: String? = null)
@Serializable data class TerminalRoute(val kind: TerminalTarget.Kind = TerminalTarget.Kind.SERVER, val container: String? = null)
@Serializable data object FilesRoute
@Serializable data class SmartRoute(val diskId: String)
@Serializable data class WebUiRoute(val path: String, val title: String)

class AdminContext(
    val container: AppContainer,
    val platform: Platform,
    val nav: NavController,
    val viewModel: ServerViewModel,
    val showMessage: (String) -> Unit,
    val onCheckCertificate: (ApiFailure) -> Unit,
)

/** Alles, wofür der API-Schlüssel nicht reicht. */
fun NavGraphBuilder.adminScreens(context: AdminContext) {
    val nav = context.nav
    page<AdminRoute> { Admin(context) }
    page<AdminSharesRoute> {
        val state by context.viewModel.storageScreen.collectAsStateWithLifecycle()
        SharesScreen(
            state.shares, { nav.navigate(ShareRoute(it.name)) }, { nav.navigate(ShareRoute()) }, leave(nav), context.viewModel::refresh, context.onCheckCertificate,
        )
    }
    page<AdminSettingsRoute> { PageListScreen(R.string.server_settings, AdminPages.settings, openPage(nav), leave(nav)) }
    page<AdminToolsRoute> { PageListScreen(R.string.tools, AdminPages.tools, openPage(nav), leave(nav)) }
    page<ShareRoute> { backStack ->
        val name = backStack.toRoute<ShareRoute>().name
        ForConnection(context) { connection -> ShareEditor(context, connection, name) }
    }
    page<TerminalRoute> { backStack ->
        val route = backStack.toRoute<TerminalRoute>()
        ForConnection(context) { connection ->
            OwnerOnly(context, connection) { TerminalPage(context, connection, TerminalTarget(route.kind, route.container)) }
        }
    }
    page<FilesRoute> { ForConnection(context) { connection -> OwnerOnly(context, connection) { FilesPage(context, connection) } } }
    page<SmartRoute> { backStack ->
        val id = backStack.toRoute<SmartRoute>().diskId
        ForConnection(context) { connection -> Smart(context, connection, id) }
    }
    page<WebUiRoute> { backStack ->
        val route = backStack.toRoute<WebUiRoute>()
        ForConnection(context) { connection -> OwnerOnly(context, connection) { WebUi(context, connection, route) } }
    }
}

@Composable
internal fun leave(nav: NavController): () -> Unit = dropUnlessResumed { nav.popBackStack() }

@Composable
internal fun openPage(nav: NavController): (WebPage) -> Unit {
    val resources = LocalResources.current
    return { nav.navigate(WebUiRoute(it.path, resources.getString(it.title))) }
}

/** Lebt so lange wie die Seite, auch während eine andere darüberliegt, und damit genauso lange wie ihre übrigen ViewModels. */
private class OpenedFor : ViewModel() {
    var connection: ServerConnection? = null
}

/** Hält den Bildschirm an dem Server fest, für den er geöffnet wurde. Wechselt der, schließt er sich, spätestens bei der Rückkehr. */
@Composable
internal fun ForConnection(context: AdminContext, content: @Composable (ServerConnection) -> Unit) {
    val current by context.container.connection.collectAsStateWithLifecycle()
    val opened = viewModel { OpenedFor() }
    val connection = opened.connection ?: current?.also { opened.connection = it } ?: return
    if (current === connection) return content(connection)
    val page = LocalViewModelStoreOwner.current as? NavBackStackEntry
    val top by context.nav.currentBackStackEntryAsState()
    // Nur sich selbst schließen, nicht eine Seite, die sich gerade darüberlegt.
    LaunchedEffect(top) { if (top?.id == page?.id) context.nav.popBackStack() }
}

/** Mit Schlüssel oder gemerktem Passwort öffnet ein Tipp eine root-Shell. Davor steht die Displaysperre des Handys. */
@Composable
private fun OwnerOnly(context: AdminContext, connection: ServerConnection, content: @Composable () -> Unit) {
    val platform = context.platform
    // Bewusst jedes Mal neu gelesen: Nach längerer Pause verschwindet auch ein offenes Terminal wieder hinter der Sperre.
    if (connection.server.isDemo || platform.ownerConfirmed) return content()
    val confirm = { platform.confirmOwner {} }
    LaunchedEffect(Unit) { confirm() }
    ScreenList {
        block("header") { SubpageHeader(connection.server.name, leave(context.nav)) }
        block("confirm") {
            MessageCard(R.drawable.ic_lock, null, stringResource(R.string.owner_confirm_text)) {
                PillButton(stringResource(R.string.unlock), confirm, icon = R.drawable.ic_fingerprint)
            }
        }
    }
}

@Composable
private fun Admin(context: AdminContext) {
    val nav = context.nav
    val scope = rememberCoroutineScope()
    val data = context.viewModel.app.collectAsStateWithLifecycle().value ?: return
    val connection = context.container.connection.collectAsStateWithLifecycle().value ?: return
    val signedIn by connection.web.signedIn.collectAsStateWithLifecycle()
    val resources = LocalResources.current
    val id = connection.server.id
    var signingIn by remember { mutableStateOf(false) }
    val access = when {
        data.viewOnly -> AdminAccess.VIEW_ONLY
        id in data.rememberedPasswords -> AdminAccess.REMEMBERED
        signedIn -> AdminAccess.SIGNED_IN
        else -> AdminAccess.SIGNED_OUT
    }
    AdminScreen(
        connection.server.name, access,
        AdminActions(
            onSignIn = { signingIn = true },
            onSignOut = { scope.launch { attempt { connection.web.signOut() } } },
            onShares = { nav.navigate(AdminSharesRoute) },
            onFiles = { nav.navigate(FilesRoute) },
            onTerminal = { nav.navigate(TerminalRoute()) },
            onForgetKey = if (data.ssh[id]?.keyInstalled != true) null else {
                {
                    scope.launch {
                        val removed = connection.terminal.forgetKey()
                        context.showMessage(resources.getString(if (removed) R.string.ssh_key_removed else R.string.ssh_key_left))
                    }
                }
            },
            onSettings = { nav.navigate(AdminSettingsRoute) },
            onTools = { nav.navigate(AdminToolsRoute) },
            onPage = openPage(nav),
        ),
    )
    if (signingIn) SignInSheet(connection.server.name, connection.web, context.platform::protectScreen, { signingIn = false }, { signingIn = false })
}

/** Ob die Anmeldung als root fehlt oder das gemerkte Passwort nicht mehr stimmt. */
private val ApiFailure?.needsSignIn get() = this is ApiFailure.SignInRequired || this is ApiFailure.PasswordRejected

@Composable
private fun ShareEditor(context: AdminContext, connection: ServerConnection, name: String?) {
    val viewModel = viewModel(key = "share") { ShareViewModel(connection, name) }
    // Sofort, damit bei schnellem Tippen keine Zeichen verloren gehen.
    val state by viewModel.state.collectAsStateWithLifecycle(context = Dispatchers.Main.immediate)
    val nav = context.nav
    val back = leave(nav)
    val resources = LocalResources.current
    LaunchedEffect(state.saved) {
        if (state.saved) {
            context.viewModel.refresh()
            context.showMessage(resources.getString(R.string.action_done))
            nav.popBackStack()
        }
    }
    ShareEditScreen(
        name, state,
        ShareActions(
            viewModel::edit, viewModel::editExport, viewModel::save, viewModel::load,
            onMore = { nav.navigate(WebUiRoute(AdminPages.sharePath(name.orEmpty()), name.orEmpty())) },
            onBack = back,
        ),
    )
    if (state.failure.needsSignIn && state.draft == null) {
        SignInSheet(connection.server.name, connection.web, context.platform::protectScreen, viewModel::load, back)
    }
}

@Composable
private fun Smart(context: AdminContext, connection: ServerConnection, diskId: String) {
    val storage by context.viewModel.storageScreen.collectAsStateWithLifecycle()
    // Zwischen zwei Abfragen kann der Speicher kurz unbekannt sein. Die Seite bleibt dann bei ihrer Platte.
    var disk by remember { mutableStateOf<Disk?>(null) }
    storage.storage.data?.allDisks?.firstOrNull { it.id == diskId }?.let { disk = it }
    val back = leave(context.nav)
    val shown = disk
    val device = shown?.device
    if (shown == null || device == null) return ScreenList {
        block("header") { SubpageHeader(stringResource(R.string.smart_values), back) }
        block("state") { LoadingCard() }
    }
    val viewModel = viewModel(key = "smart") { SmartViewModel(connection, shown.name, device) }
    val report by viewModel.report.collectAsStateWithLifecycle()
    // Nach dem Aufwecken gibt es Werte, die vorher fehlten.
    var wasAsleep by remember { mutableStateOf(shown.spinning == false) }
    LaunchedEffect(shown.spinning) {
        if (wasAsleep && shown.spinning == true) viewModel.load()
        wasAsleep = shown.spinning == false
    }
    val wake = ServerAction.SpinDisk(shown.name, up = true)
    SmartScreen(
        shown, report, viewModel::load, context.onCheckCertificate, back,
        onWake = { context.viewModel.request(wake) }.takeIf { shown.spinning == false && storage.storage.data?.canSpin == true },
        waking = storage.access.isRunning(wake.target),
    )
    if (report.failure.needsSignIn) SignInSheet(connection.server.name, connection.web, context.platform::protectScreen, viewModel::load, back)
}

@Composable
private fun TerminalPage(context: AdminContext, connection: ServerConnection, target: TerminalTarget) {
    val viewModel = viewModel(key = "terminal") { TerminalViewModel(connection, target, context.container.scope) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    val title = stringResource(AdminPages.managementAccess.title)
    // Im Verlauf stehen oft Schlüssel und Passwörter. Die Demo zeigt nur Beispiele.
    if (!connection.server.isDemo) ProtectScreen(context.platform::protectScreen)
    LifecycleStartEffect(viewModel) {
        viewModel.returned()
        onStopOrDispose { viewModel.left() }
    }
    val resources = LocalResources.current
    val contentResolver = LocalContext.current.contentResolver
    TerminalScreen(
        viewModel.serverName, target, state,
        TerminalActions(
            viewModel::connect, viewModel::signIn, viewModel::trustHost, viewModel::setPort,
            onTurnOnSsh = { context.nav.navigate(WebUiRoute(AdminPages.managementAccess.path, title)) },
            onSaveLog = { file ->
                viewModel.saveLog({ contentResolver.openOutputStream(file, "wt") }) { complete ->
                    context.showMessage(
                        resources.getString(
                            when (complete) {
                                true -> R.string.log_saved
                                false -> R.string.log_saved_partly
                                null -> R.string.download_failed
                            },
                        ),
                    )
                }
            },
            onBack = leave(context.nav),
        ),
    )
}

@Composable
private fun WebUi(context: AdminContext, connection: ServerConnection, route: WebUiRoute) {
    val viewModel = viewModel(key = "web") { WebUiViewModel(connection) }
    val back = leave(context.nav)
    val state = viewModel.state.collectAsStateWithLifecycle().value
    if (state is WebUiState.Ready) {
        WebUiScreen(
            route.title, route.path, state.session,
            WebUiActions(viewModel::sessionExpired, { context.platform.openWebPage(it) }, viewModel::download, viewModel::load, back),
            awaitNetworkChange = { context.container.network.first { it != state.session.network } },
        )
        return
    }
    ScreenList {
        block("header") { SubpageHeader(route.title, back) }
        block("state") {
            val failure = (state as? WebUiState.Failed)?.failure
            Column {
                when {
                    failure == null || failure.needsSignIn -> LoadingCard()
                    connection.server.isDemo -> MessageCard(R.drawable.ic_browser, null, stringResource(R.string.web_ui_demo))
                    else -> SectionContent(io.github.phil1998n.raidboard.data.Section<Unit>(failure = failure), viewModel::load, context.onCheckCertificate) {}
                }
            }
        }
    }
    if ((state as? WebUiState.Failed)?.failure.needsSignIn) {
        SignInSheet(connection.server.name, connection.web, context.platform::protectScreen, viewModel::load, back)
    }
}
