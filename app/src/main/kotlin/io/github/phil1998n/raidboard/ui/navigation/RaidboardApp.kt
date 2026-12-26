// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.navigation

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExitTransition
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.dropUnlessResumed
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavController
import androidx.navigation.NavDestination.Companion.hasRoute
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.AppLanguage
import io.github.phil1998n.raidboard.AppTheme
import io.github.phil1998n.raidboard.BuildConfig
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.data.store.NavigationArea
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.TerminalTarget
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.admin.AdminPages
import io.github.phil1998n.raidboard.ui.screens.admin.SignInSheet
import io.github.phil1998n.raidboard.ui.screens.docker.BatchBarSpace
import io.github.phil1998n.raidboard.ui.screens.docker.ContainerActions
import io.github.phil1998n.raidboard.ui.screens.docker.ContainerScreen
import io.github.phil1998n.raidboard.ui.screens.docker.DockerScreen
import io.github.phil1998n.raidboard.ui.screens.docker.LogScreen
import io.github.phil1998n.raidboard.ui.screens.notifications.NotificationsScreen
import io.github.phil1998n.raidboard.ui.screens.overview.NetworkScreen
import io.github.phil1998n.raidboard.ui.screens.overview.OverviewActions
import io.github.phil1998n.raidboard.ui.screens.overview.OverviewLayout
import io.github.phil1998n.raidboard.ui.screens.overview.OverviewScreen
import io.github.phil1998n.raidboard.ui.screens.settings.CreditsScreen
import io.github.phil1998n.raidboard.ui.screens.settings.LicensesScreen
import io.github.phil1998n.raidboard.ui.screens.settings.OverviewEditActions
import io.github.phil1998n.raidboard.ui.screens.settings.OverviewEditScreen
import io.github.phil1998n.raidboard.ui.screens.settings.ServerSheet
import io.github.phil1998n.raidboard.ui.screens.settings.SettingsActions
import io.github.phil1998n.raidboard.ui.screens.settings.SettingsScreen
import io.github.phil1998n.raidboard.ui.screens.settings.WatchActions
import io.github.phil1998n.raidboard.ui.screens.settings.WatchScreen
import io.github.phil1998n.raidboard.ui.screens.setup.AddServerActions
import io.github.phil1998n.raidboard.ui.screens.setup.AddServerScreen
import io.github.phil1998n.raidboard.ui.screens.setup.WelcomeScreen
import io.github.phil1998n.raidboard.ui.screens.storage.DiskScreen
import io.github.phil1998n.raidboard.ui.screens.storage.ParityHistoryScreen
import io.github.phil1998n.raidboard.ui.screens.storage.StorageScreen
import io.github.phil1998n.raidboard.ui.screens.vms.VmsScreen
import io.github.phil1998n.raidboard.ui.state.AddServerUiState
import io.github.phil1998n.raidboard.ui.state.AddServerViewModel
import io.github.phil1998n.raidboard.ui.state.ServerViewModel
import io.github.phil1998n.raidboard.ui.state.readyStatus
import io.github.phil1998n.raidboard.ui.theme.Raid
import io.github.phil1998n.raidboard.watch.Watcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

@Serializable data object OverviewRoute
@Serializable data object StorageRoute
@Serializable data object DockerRoute
@Serializable data object VmsRoute
@Serializable data object NotificationsRoute
@Serializable data object SettingsRoute
@Serializable data object LicensesRoute
@Serializable data object CreditsRoute
@Serializable data object ParityHistoryRoute
@Serializable data object NetworkRoute
@Serializable data object WatchRoute
@Serializable data object OverviewEditRoute
@Serializable data class DiskRoute(val id: String)
@Serializable data class ContainerRoute(val id: String, val name: String)
@Serializable data class LogRoute(val id: String, val name: String)
@Serializable data class AddServerRoute(val extendServerId: String? = null)

private val tabs = listOf(
    Tab(OverviewRoute, R.string.nav_overview, R.drawable.ic_house),
    Tab(StorageRoute, R.string.nav_storage, R.drawable.ic_hard_drives, NavigationArea.STORAGE),
    Tab(DockerRoute, R.string.nav_docker, R.drawable.ic_cube, NavigationArea.DOCKER),
    Tab(VmsRoute, R.string.nav_vms, R.drawable.ic_desktop, NavigationArea.VMS),
    Tab(AdminRoute, R.string.nav_admin, R.drawable.ic_sliders_horizontal, NavigationArea.ADMIN),
)

private val NavBackStackEntry.isTab get() = tabs.any { destination.hasRoute(it.route::class) }
private val AnimatedContentTransitionScope<NavBackStackEntry>.betweenTabs get() = initialState.isTab && targetState.isTab

/** Was nur die Activity kann. */
interface Platform {
    val language: AppLanguage
    fun setLanguage(language: AppLanguage)
    val theme: AppTheme get() = AppTheme.SYSTEM
    fun setTheme(theme: AppTheme) = Unit
    val lockAvailable: Boolean
    /** [private]: ohne Verlauf, für die Freigabe mit Schlüssel in der Rücksprungadresse. */
    fun openWebPage(url: String, private: Boolean = false): Boolean

    /** Sperrt Bildschirmfotos. Zu jedem `true` gehört genau ein `false`, siehe [ProtectScreen]. */
    fun protectScreen(protect: Boolean)
    fun returnToApp()

    /** Ändert die App-Sperre erst nach erfolgreicher Bestätigung. */
    fun confirmLockChange(onConfirmed: () -> Unit)

    /** Ob sich die Person seit dem Öffnen der App schon ausgewiesen hat oder das Handy keine Displaysperre hat.
     * Nach längerer Pause wieder `false`. Compose beobachtet den Wert. */
    val ownerConfirmed: Boolean
    fun confirmOwner(onConfirmed: () -> Unit)

    /** Manche Startbildschirme nehmen Widgets nur aus ihrer eigenen Auswahl an. */
    val canAddWidget: Boolean get() = false
    fun addWidget() = Unit

    /** Ab Android 13 bietet das System die Kachel auf Nachfrage an. */
    val canAddTile: Boolean get() = false
    fun addTile() = Unit

    /** Benachrichtigungen aufs Handy. `null` blendet sie aus. */
    val watcher: Watcher? get() = null
    val notificationsAllowed: Boolean get() = false

    /** Fragt nach der Berechtigung, wenn nötig. [onAnswered] kommt auch nach einem Nein. */
    fun askForNotifications(onAnswered: () -> Unit) = onAnswered()
    fun openNotificationSettings() = Unit
}

@Composable
fun RaidboardApp(container: AppContainer, platform: Platform) {
    val viewModel = viewModel { ServerViewModel(container) }
    var wasLeft by remember { mutableStateOf(false) }
    LifecycleStartEffect(viewModel) {
        // Sofort nachfragen statt erst mit der nächsten Runde. Beim ersten Öffnen fragt ohnehin alles.
        if (wasLeft) viewModel.refresh()
        onStopOrDispose { wasLeft = true }
    }
    val data = viewModel.app.collectAsStateWithLifecycle().value ?: return
    val nav = rememberNavController()
    val entry by nav.currentBackStackEntryAsState()
    val destination = entry?.destination
    val snackbar = remember { SnackbarHostState() }
    val context = LocalContext.current
    val resources = LocalResources.current
    var sheetOpen by remember { mutableStateOf(false) }
    var certificateFailure by remember { mutableStateOf<ApiFailure?>(null) }

    LaunchedEffect(viewModel) {
        viewModel.results.collect { result ->
            result.batch?.takeIf { it.failed.isNotEmpty() }?.let { batch ->
                val text = resources.getString(R.string.batch_done, batch.done, batch.done + batch.failed.size, batch.failed.joinToString(", "))
                snackbar.showSnackbar(listOfNotNull(text, batch.failure?.text(context)).joinToString(" "))
                return@collect
            }
            val done = when (val updates = result.updates) {
                null -> resources.getString(R.string.action_done)
                0 -> resources.getString(R.string.no_updates_found)
                else -> resources.getQuantityString(R.plurals.updates_ready, updates, updates)
            }
            snackbar.showSnackbar(result.failure?.text(context) ?: done)
        }
    }

    val scope = rememberCoroutineScope()
    val admin = AdminContext(container, platform, nav, viewModel, { message -> scope.launch { snackbar.showSnackbar(message) } }, { certificateFailure = it })
    var settingUpAccess by remember { mutableStateOf(false) }
    var selecting by remember { mutableStateOf(false) }

    val toOpen by container.notificationsToOpen.collectAsStateWithLifecycle()
    LaunchedEffect(toOpen, data.activeServer?.id, entry == null) {
        val wanted = toOpen ?: return@LaunchedEffect
        when {
            // Vor der ersten Seite gibt es noch nichts, worüber sich die Meldungen legen könnten.
            entry == null -> return@LaunchedEffect
            data.servers.none { it.id == wanted } -> container.notificationsOpened()
            data.activeServer?.id != wanted -> viewModel.activate(wanted)
            else -> {
                container.notificationsOpened()
                nav.navigate(NotificationsRoute) { launchSingleTop = true }
            }
        }
    }

    val shared by container.filesToUpload.collectAsStateWithLifecycle()
    var choosingServer by remember { mutableStateOf(false) }
    val openFiles = { nav.navigate(FilesRoute) { launchSingleTop = true } }
    LaunchedEffect(shared, entry == null) {
        when {
            shared == null || entry == null -> choosingServer = false
            data.activeServer == null || data.viewOnly -> {
                container.uploadLater(null)
                snackbar.showSnackbar(resources.getString(if (data.viewOnly) R.string.admin_view_only else R.string.share_no_server))
            }
            // Nichts soll auf dem falschen Server landen, auch nicht nur in der Demo.
            data.servers.any { it.id != data.activeServer?.id } -> choosingServer = true
            else -> openFiles()
        }
    }

    val server = data.activeServer
    val showNavigation = server != null && tabs.any { destination?.hasRoute(it.route::class) == true }
    Box(Modifier.fillMaxSize().background(Raid.colors.background)) {
        CompositionLocalProvider(
            LocalNavigationSpace provides if (showNavigation) NavigationSpace else 0.dp,
            LocalContentColor provides Raid.colors.text,
        ) {
            NavHost(
                nav, startDestination = OverviewRoute,
                enterTransition = { if (betweenTabs) Transitions.switchIn else Transitions.openIn },
                exitTransition = { if (betweenTabs) Transitions.switchOut else Transitions.openOut },
                popEnterTransition = { if (betweenTabs) Transitions.switchIn else Transitions.backIn },
                popExitTransition = { if (betweenTabs) Transitions.switchOut else Transitions.backOut },
                // Ohne diese beiden verkleinert die Bibliothek die Seite bei der Zurück-Geste.
                predictivePopEnterTransition = { if (betweenTabs) Transitions.switchIn else Transitions.gestureIn },
                predictivePopExitTransition = { if (betweenTabs) Transitions.switchOut else Transitions.gestureOut },
            ) {
                page<OverviewRoute> {
                    if (server == null) {
                        WelcomeScreen(onAdd = { nav.navigate(AddServerRoute()) }, onDemo = { viewModel.activate(Server.DEMO_ID) })
                    } else {
                        Overview(viewModel, server, OverviewLayout(data.overviewOrder, data.hiddenOverview, data.hiddenAreas), nav, { sheetOpen = true }, { certificateFailure = it }, { settingUpAccess = true })
                    }
                }
                page<StorageRoute> {
                    val state by viewModel.storageScreen.collectAsStateWithLifecycle()
                    StorageScreen(state, viewModel::request, { nav.navigate(DiskRoute(it.id)) }, viewModel::refresh, { certificateFailure = it }, { nav.navigate(ShareRoute(it.name)) }, { nav.navigate(ParityHistoryRoute) }, { settingUpAccess = true })
                }
                page<ParityHistoryRoute> {
                    val state by viewModel.parityScreen.collectAsStateWithLifecycle()
                    ParityHistoryScreen(state, back(nav), viewModel::refresh, { certificateFailure = it })
                }
                page<NetworkRoute> {
                    val state by viewModel.overview.collectAsStateWithLifecycle()
                    NetworkScreen(state.network, back(nav), viewModel::refresh, { certificateFailure = it })
                }
                page<DiskRoute> { backStack ->
                    val state by viewModel.storageScreen.collectAsStateWithLifecycle()
                    DiskScreen(
                        state, backStack.toRoute<DiskRoute>().id, back(nav), viewModel::refresh, { certificateFailure = it }, viewModel::request,
                        onSmart = { nav.navigate(SmartRoute(it.id)) }, onSetUpAccess = { settingUpAccess = true },
                    )
                }
                page<DockerRoute> {
                    val state by viewModel.docker.collectAsStateWithLifecycle()
                    DockerScreen(
                        state, { nav.navigate(ContainerRoute(it.id, it.name)) }, viewModel::request, viewModel::refresh, { certificateFailure = it },
                        onSelecting = { selecting = it },
                    )
                }
                page<VmsRoute> {
                    val state by viewModel.vmScreen.collectAsStateWithLifecycle()
                    VmsScreen(state, viewModel::request, viewModel::refresh, { certificateFailure = it })
                }
                page<NotificationsRoute> {
                    val state by viewModel.notifications.collectAsStateWithLifecycle()
                    NotificationsScreen(
                        state, viewModel::request, back(nav), viewModel::refresh, { certificateFailure = it },
                        onWatch = if (platform.watcher != null) ({ nav.navigate(WatchRoute) }) else null,
                    )
                }
                page<ContainerRoute> { backStack ->
                    val route = backStack.toRoute<ContainerRoute>()
                    val flow = remember(route.id) { viewModel.containerDetail(route.id) }
                    val state by flow.collectAsStateWithLifecycle(null)
                    val onBack = back(nav)
                    state?.let {
                        ContainerScreen(
                            it, route.name,
                            ContainerActions(
                                onAction = viewModel::request,
                                onOpenWebUi = { url -> platform.openWebPage(url) },
                                onLog = { nav.navigate(LogRoute(route.id, route.name)) },
                                onTerminal = { kind -> nav.navigate(TerminalRoute(kind, route.name)) },
                                onEdit = { nav.navigate(WebUiRoute(AdminPages.containerPath(route.name), route.name)) },
                                onPin = { viewModel.setPinned(route.name, it) },
                                onSize = { viewModel.containerSize(route.id) },
                                onSignIn = { settingUpAccess = true },
                                onBack = onBack,
                                onRetry = viewModel::refresh,
                            ),
                        )
                    }
                }
                page<LogRoute> { backStack ->
                    val route = backStack.toRoute<LogRoute>()
                    val flow = remember(route.id) { viewModel.containerDetail(route.id) }
                    val state by flow.collectAsStateWithLifecycle(null)
                    val onBack = back(nav)
                    val onFullLog = { nav.navigate(TerminalRoute(TerminalTarget.Kind.CONTAINER_LOG, route.name)) }
                    state?.let {
                        val possible = !it.access.viewOnly && TerminalTarget.CONTAINER_NAME.matches(route.name)
                        LogScreen(it, route.name, onBack, viewModel::refresh, onFullLog.takeIf { possible })
                    }
                }
                page<SettingsRoute> {
                    SettingsScreen(
                        data, platform.lockAvailable, platform.language, platform.theme, BuildConfig.VERSION_NAME,
                        SettingsActions(
                            onLock = { enabled -> platform.confirmLockChange { viewModel.setLockEnabled(enabled) } },
                            onViewOnly = viewModel::setViewOnly,
                            onAreaVisible = viewModel::setAreaVisible,
                            onAdd = { nav.navigate(AddServerRoute()) },
                            onAddRemote = { nav.navigate(AddServerRoute(it.id)) },
                            onRemoveRemote = viewModel::removeRemoteAddress,
                            onRemove = { viewModel.remove(it.id) },
                            onWake = { server, addresses -> viewModel.setWake(server.id, addresses) },
                            onLanguage = platform::setLanguage,
                            onTheme = platform::setTheme,
                            onOverview = { nav.navigate(OverviewEditRoute) },
                            onAddWidget = if (platform.canAddWidget) platform::addWidget else null,
                            onAddTile = if (platform.canAddTile) platform::addTile else null,
                            onWatch = if (platform.watcher != null) ({ nav.navigate(WatchRoute) }) else null,
                            onPlugin = if (server != null) ({ nav.navigate(PluginRoute) }) else null,
                            onCredits = { nav.navigate(CreditsRoute) },
                            onPrivacy = { platform.openWebPage(resources.getString(R.string.privacy_url)) },
                            onLicenses = { nav.navigate(LicensesRoute) },
                            onBack = back(nav),
                        ),
                    )
                }
                page<WatchRoute> {
                    val plugin by viewModel.plugin.collectAsStateWithLifecycle()
                    platform.watcher?.let { Watch(it, platform, data.servers, server?.isDemo == false, plugin.readyStatus != null, nav) }
                }
                page<OverviewEditRoute> {
                    OverviewEditScreen(
                        data.overviewOrder, data.hiddenOverview,
                        OverviewEditActions(viewModel::setOverviewOrder, viewModel::setOverviewVisible, viewModel::resetOverview, back(nav)),
                    )
                }
                page<CreditsRoute> {
                    CreditsScreen(
                        onProject = { platform.openWebPage(resources.getString(R.string.project_url)) },
                        onLicenses = { nav.navigate(LicensesRoute) },
                        onBack = back(nav),
                    )
                }
                adminScreens(admin)
                pluginScreens(admin)
                page<LicensesRoute> { LicensesScreen(back(nav)) }
                page<AddServerRoute> { backStack ->
                    AddServer(container, platform, backStack.toRoute<AddServerRoute>().extendServerId, nav, snackbar)
                }
            }
        }
        AnimatedVisibility(showNavigation, Modifier.align(Alignment.BottomCenter), enter = Transitions.switchIn, exit = ExitTransition.None) {
            FloatingNavigation(
                // Wer einen ausgeblendeten Bereich über die Übersicht öffnet, sieht ihn solange in der Leiste.
                tabs.filter { it.area !in data.hiddenAreas || destination?.hasRoute(it.route::class) == true },
                { destination?.hasRoute(it.route::class) == true }, { nav.openTab(it.route) },
            )
        }
        SnackbarHost(
            snackbar,
            Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom))
                // Während einer Auswahl schwebt dort noch die Aktionsleiste.
                .padding(bottom = (if (showNavigation) NavigationSpace else 0.dp) + if (selecting) BatchBarSpace else 0.dp),
        )
    }

    if (sheetOpen) {
        ServerSheet(
            data,
            onSelect = { sheetOpen = false; viewModel.activate(it) },
            onAdd = { sheetOpen = false; nav.navigate(AddServerRoute()) },
            onSettings = { sheetOpen = false; nav.navigate(SettingsRoute) },
            onDismiss = { sheetOpen = false },
        )
    }
    if (choosingServer) ActionSheet(
        stringResource(R.string.share_target),
        data.servers.map { choice ->
            SheetAction(if (choice.id == server?.id) R.drawable.ic_check else R.drawable.ic_hard_drives, choice.name) {
                // Erst auf der Seite des richtigen Servers gibt es ein Ziel.
                scope.launch {
                    if (choice.id != server?.id) viewModel.activate(choice.id)
                    container.connection.first { it?.server?.id == choice.id }
                    openFiles()
                }
            }
        },
        { choosingServer = false },
    )
    if (settingUpAccess) {
        val connection = container.connection.collectAsStateWithLifecycle().value
        if (connection == null) settingUpAccess = false
        else SignInSheet(connection.server.name, connection.web, platform::protectScreen, { settingUpAccess = false; viewModel.refresh() }, { settingUpAccess = false })
    }
    viewModel.confirmation.collectAsStateWithLifecycle().value?.let {
        val canConfirm by viewModel.canConfirm.collectAsStateWithLifecycle(true)
        ActionConfirmation(it.copy(checking = it.checking || !canConfirm), it.serverName, viewModel::confirm, viewModel::dismissConfirmation, platform::protectScreen)
    }
    certificateFailure?.let { failure ->
        CertificateSheet(failure, viewModel) { certificateFailure = null }
    }
}

/** Ignoriert Doppeltippen während des Übergangs, sonst wäre am Ende gar kein Screen mehr offen. */
@Composable
private fun back(nav: NavController): () -> Unit = dropUnlessResumed { nav.popBackStack() }

private fun NavController.openTab(route: Any) = navigate(route) {
    popUpTo(graph.findStartDestination().id) { saveState = true }
    launchSingleTop = true
    restoreState = true
}

@Composable
private fun Overview(
    viewModel: ServerViewModel, server: Server, layout: OverviewLayout, nav: NavController,
    onSwitch: () -> Unit, onCheckCertificate: (ApiFailure) -> Unit, onSetUpAccess: () -> Unit,
) {
    val state by viewModel.overview.collectAsStateWithLifecycle()
    val servers by viewModel.servers.collectAsStateWithLifecycle()
    val unread by viewModel.unreadCounts.collectAsStateWithLifecycle()
    OverviewScreen(
        server, servers, state,
        // Veraltete Zahlen erscheinen nicht als Punkt an der Glocke.
        unread.takeUnless(Section<*>::isStale)?.data?.total ?: 0,
        layout,
        OverviewActions(
            onSwitchServer = onSwitch,
            onSelectServer = viewModel::activate,
            onNotifications = { nav.navigate(NotificationsRoute) },
            onSettings = { nav.navigate(SettingsRoute) },
            onStorage = { nav.openTab(StorageRoute) },
            onDisk = { nav.navigate(DiskRoute(it.id)) },
            onContainers = { nav.openTab(DockerRoute) },
            onVms = { nav.openTab(VmsRoute) },
            onRetry = viewModel::refresh,
            onCheckCertificate = onCheckCertificate,
            onSetUpAccess = onSetUpAccess,
            onAction = viewModel::request,
            onTerminal = { nav.navigate(TerminalRoute()) { launchSingleTop = true } },
            onFiles = { nav.navigate(FilesRoute) { launchSingleTop = true } },
            onNetwork = { nav.navigate(NetworkRoute) },
            onWake = viewModel::wake,
            onHistory = { nav.navigate(HistoryRoute) },
            onPlans = { nav.navigate(PlansRoute) },
        ),
    )
}

@Composable
private fun Watch(watcher: Watcher, platform: Platform, servers: List<Server>, connected: Boolean, hasPlugin: Boolean, nav: NavController) {
    val data by watcher.data.collectAsStateWithLifecycle()
    var allowed by remember { mutableStateOf(platform.notificationsAllowed) }
    // Auch nach der Rückkehr aus den Android-Einstellungen.
    LifecycleResumeEffect(Unit) {
        allowed = platform.notificationsAllowed
        onPauseOrDispose {}
    }
    val asking = { then: () -> Unit -> platform.askForNotifications { allowed = platform.notificationsAllowed; then() } }
    val unraidSettings = stringResource(AdminPages.notifications.title)
    WatchScreen(
        servers, data ?: return, allowed,
        WatchActions(
            onEnabled = { server, enabled -> if (enabled) asking { watcher.setEnabled(server, true) } else watcher.setEnabled(server, false) },
            onHttp = { server, allow -> watcher.setHttpInBackground(server, allow) },
            onOpenSettings = platform::openNotificationSettings,
            onTest = { asking { if (allowed) watcher.sendTest() else platform.openNotificationSettings() } },
            onPlugin = if (connected && hasPlugin) ({ nav.navigate(PluginRoute) }) else null,
            onUnraidSettings = if (connected) ({ nav.navigate(WebUiRoute(AdminPages.notifications.path, unraidSettings)) }) else null,
            onBack = back(nav),
        ),
    )
}

@Composable
private fun CertificateSheet(failure: ApiFailure, viewModel: ServerViewModel, onClose: () -> Unit) {
    val (address, certificate) = when (failure) {
        is ApiFailure.CertificateChanged -> failure.address to failure.certificate
        is ApiFailure.CertificateUntrusted -> failure.address to failure.certificate
        else -> return
    }
    val changed = failure is ApiFailure.CertificateChanged
    FloatingSheet(onClose) { close ->
        SheetTitle(
            stringResource(if (changed) R.string.cert_changed_title else R.string.cert_title),
            stringResource(if (changed) R.string.cert_changed_text else R.string.cert_text),
        )
        CertificateDetails(address, certificate)
        val trust = { close { viewModel.trustCertificate(address, certificate); onClose() } }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (changed) {
                // Ein neues Zertifikat kann auch ein fremdes Gerät sein. Betont ist deshalb der sichere Weg.
                PillButton(stringResource(R.string.cancel), { close(onClose) }, icon = R.drawable.ic_x)
                QuietButton(stringResource(R.string.cert_trust), trust, color = Raid.colors.bad)
            } else {
                PillButton(stringResource(R.string.cert_trust), trust, icon = R.drawable.ic_shield_check)
                QuietButton(stringResource(R.string.cancel), { close(onClose) })
            }
        }
    }
}

@Composable
private fun AddServer(
    container: AppContainer,
    platform: Platform,
    extendServerId: String?,
    nav: NavController,
    snackbar: SnackbarHostState,
) {
    val doneText = stringResource(R.string.key_browser_done)
    val noBrowser = stringResource(R.string.no_browser)
    val viewModel = viewModel { AddServerViewModel(container, extendServerId, doneText) }
    // Sofort statt erst mit dem nächsten Durchlauf, sonst gehen bei schnellem Tippen Zeichen verloren.
    val state by viewModel.uiState.collectAsStateWithLifecycle(context = Dispatchers.Main.immediate)
    var browserMissing by remember { mutableIntStateOf(0) }

    // Die Suche läuft nur, solange nach einer Adresse gefragt ist.
    val searching = state.step == AddServerUiState.Step.Address && extendServerId == null
    val found = if (searching) remember { container.finder.search() }.collectAsStateWithLifecycle(emptyList()).value else emptyList()

    if (state.step is AddServerUiState.Step.Key) ProtectScreen(platform::protectScreen)
    LaunchedEffect(state.finished) { if (state.finished) nav.popBackStack() }
    LaunchedEffect(browserMissing) { if (browserMissing > 0) snackbar.showSnackbar(noBrowser) }
    BackHandler(state.step != AddServerUiState.Step.Address) {
        viewModel.back()
    }
    val leave = back(nav)
    AddServerScreen(
        state, found,
        AddServerActions(
            onAddress = viewModel::setAddress,
            onCheckAddress = viewModel::checkAddress,
            onFound = {
                viewModel.setAddress(it.address)
                viewModel.checkAddress()
            },
            onTrustCertificate = viewModel::trustCertificate,
            onFollowRedirect = viewModel::followRedirect,
            onAcceptUnencrypted = viewModel::acceptUnencrypted,
            onAllowControl = viewModel::setAllowControl,
            onOpenBrowser = {
                val page = viewModel.startAuthorization(platform::returnToApp)
                if (page != null && !platform.openWebPage(page, private = true)) {
                    viewModel.cancelAuthorization()
                    browserMissing++
                }
            },
            onCancelBrowser = viewModel::cancelAuthorization,
            onSubmitKey = viewModel::submitKey,
            onBack = { if (state.step == AddServerUiState.Step.Address) leave() else viewModel.back() },
        ),
    )
}
