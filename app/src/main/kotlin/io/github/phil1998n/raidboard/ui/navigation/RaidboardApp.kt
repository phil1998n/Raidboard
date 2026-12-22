package io.github.phil1998n.raidboard.ui.navigation

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.Dashboard
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.ViewInAr
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavController
import androidx.navigation.NavDestination.Companion.hasRoute
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.BuildConfig
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.Section
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.ui.components.ActionConfirmation
import io.github.phil1998n.raidboard.ui.components.CertificateDetails
import io.github.phil1998n.raidboard.ui.components.text
import io.github.phil1998n.raidboard.ui.screens.docker.ContainerScreen
import io.github.phil1998n.raidboard.ui.screens.docker.DockerScreen
import io.github.phil1998n.raidboard.ui.screens.notifications.NotificationsScreen
import io.github.phil1998n.raidboard.ui.screens.overview.OverviewScreen
import io.github.phil1998n.raidboard.ui.screens.settings.ServerSheet
import io.github.phil1998n.raidboard.ui.screens.settings.SettingsActions
import io.github.phil1998n.raidboard.ui.screens.settings.SettingsScreen
import io.github.phil1998n.raidboard.ui.screens.setup.AddServerActions
import io.github.phil1998n.raidboard.ui.screens.setup.AddServerScreen
import io.github.phil1998n.raidboard.ui.screens.setup.WelcomeScreen
import io.github.phil1998n.raidboard.ui.screens.storage.StorageScreen
import io.github.phil1998n.raidboard.ui.screens.vms.VmsScreen
import io.github.phil1998n.raidboard.ui.state.AddServerViewModel
import io.github.phil1998n.raidboard.ui.state.ServerViewModel
import kotlinx.serialization.Serializable

@Serializable data object OverviewRoute
@Serializable data object StorageRoute
@Serializable data object DockerRoute
@Serializable data object VmsRoute
@Serializable data object NotificationsRoute
@Serializable data object SettingsRoute
@Serializable data class ContainerRoute(val id: String, val name: String)
@Serializable data class AddServerRoute(val extendServerId: String? = null)

private data class Tab(val route: Any, val label: Int, val icon: ImageVector)

private val tabs = listOf(
    Tab(OverviewRoute, R.string.nav_overview, Icons.Outlined.Dashboard),
    Tab(StorageRoute, R.string.nav_storage, Icons.Outlined.Storage),
    Tab(DockerRoute, R.string.nav_docker, Icons.Outlined.ViewInAr),
    Tab(VmsRoute, R.string.nav_vms, Icons.Outlined.Computer),
)

/** Was nur die Activity kann. */
interface Platform {
    val lockAvailable: Boolean
    /** [private]: ohne Verlauf, für die Freigabe mit Schlüssel in der Rücksprungadresse. */
    fun openWebPage(url: String, private: Boolean = false): Boolean

    /** Sperrt Bildschirmfotos, solange ein Schlüssel eingegeben werden kann. */
    fun protectScreen(protect: Boolean)
    fun returnToApp()

    /** Ändert die App-Sperre erst nach erfolgreicher Bestätigung. */
    fun confirmLockChange(onConfirmed: () -> Unit)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RaidboardApp(container: AppContainer, platform: Platform) {
    val viewModel = viewModel { ServerViewModel(container) }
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
            snackbar.showSnackbar(result.failure?.text(context) ?: resources.getString(R.string.action_done))
        }
    }

    val onTab = tabs.any { destination?.hasRoute(it.route::class) == true }
    val server = data.activeServer
    Scaffold(
        topBar = {
            when {
                onTab && server == null -> Unit
                onTab && server != null -> ServerBar(viewModel, server, { sheetOpen = true }) { nav.navigate(NotificationsRoute) }
                destination != null -> TopAppBar(
                    title = {
                        Text(
                            when {
                                destination.hasRoute<ContainerRoute>() -> entry?.toRoute<ContainerRoute>()?.name.orEmpty()
                                destination.hasRoute<SettingsRoute>() -> stringResource(R.string.settings)
                                destination.hasRoute<NotificationsRoute>() -> stringResource(R.string.notifications)
                                entry?.takeIf { destination.hasRoute<AddServerRoute>() }
                                    ?.toRoute<AddServerRoute>()?.extendServerId != null -> stringResource(R.string.add_remote_title)
                                else -> stringResource(R.string.add_title)
                            },
                        )
                    },
                    navigationIcon = {
                        IconButton({ nav.popBackStack() }) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back))
                        }
                    },
                )
            }
        },
        bottomBar = {
            if (onTab && server != null) NavigationBar {
                tabs.forEach { tab ->
                    NavigationBarItem(
                        selected = destination?.hasRoute(tab.route::class) == true,
                        onClick = { nav.openTab(tab.route) },
                        icon = { Icon(tab.icon, contentDescription = null) },
                        label = { Text(stringResource(tab.label)) },
                    )
                }
            }
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        Box(Modifier.padding(padding)) {
            NavHost(nav, startDestination = OverviewRoute) {
                composable<OverviewRoute> {
                    if (server == null) {
                        WelcomeScreen(
                            onAdd = { nav.navigate(AddServerRoute()) },
                            onDemo = { viewModel.activate(Server.DEMO_ID) },
                        )
                    } else {
                        val state by viewModel.overview.collectAsStateWithLifecycle()
                        OverviewScreen(state, viewModel::refresh, { certificateFailure = it })
                    }
                }
                composable<StorageRoute> {
                    val state by viewModel.storageScreen.collectAsStateWithLifecycle()
                    StorageScreen(state, viewModel::request, viewModel::refresh, { certificateFailure = it })
                }
                composable<DockerRoute> {
                    val state by viewModel.docker.collectAsStateWithLifecycle()
                    DockerScreen(
                        state, { id -> nav.navigate(ContainerRoute(id, state.containers.data?.find { it.id == id }?.name.orEmpty())) },
                        viewModel::request, viewModel::refresh, { certificateFailure = it },
                    )
                }
                composable<VmsRoute> {
                    val state by viewModel.vmScreen.collectAsStateWithLifecycle()
                    VmsScreen(state, viewModel::request, viewModel::refresh, { certificateFailure = it })
                }
                composable<NotificationsRoute> {
                    val state by viewModel.notifications.collectAsStateWithLifecycle()
                    NotificationsScreen(state, viewModel::request, viewModel::refresh)
                }
                composable<ContainerRoute> { backStack ->
                    val id = backStack.toRoute<ContainerRoute>().id
                    val flow = remember(id) { viewModel.containerDetail(id) }
                    val state by flow.collectAsStateWithLifecycle(null)
                    state?.let {
                        ContainerScreen(it, viewModel::request, { url -> platform.openWebPage(url) }, viewModel::refresh)
                    }
                }
                composable<SettingsRoute> {
                    SettingsScreen(
                        data, platform.lockAvailable, BuildConfig.VERSION_NAME,
                        SettingsActions(
                            onLock = { enabled -> platform.confirmLockChange { viewModel.setLockEnabled(enabled) } },
                            onViewOnly = viewModel::setViewOnly,
                            onAddRemote = { nav.navigate(AddServerRoute(it.id)) },
                            onRemoveRemote = viewModel::removeRemoteAddress,
                            onRemove = { viewModel.remove(it.id) },
                        ),
                    )
                }
                composable<AddServerRoute> { backStack ->
                    AddServer(container, platform, backStack.toRoute<AddServerRoute>().extendServerId, nav, snackbar)
                }
            }
        }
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
    viewModel.confirmation.collectAsStateWithLifecycle().value?.let {
        ActionConfirmation(it, viewModel::confirm, viewModel::dismissConfirmation)
    }
    certificateFailure?.let { failure ->
        CertificateDialog(failure, viewModel) { certificateFailure = null }
    }
}

private fun NavController.openTab(route: Any) = navigate(route) {
    popUpTo(graph.findStartDestination().id) { saveState = true }
    launchSingleTop = true
    restoreState = true
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ServerBar(viewModel: ServerViewModel, server: Server, onSwitch: () -> Unit, onNotifications: () -> Unit) {
    val unread by viewModel.unreadCounts.collectAsStateWithLifecycle()
    TopAppBar(
        title = {
            TextButton(onSwitch) {
                Text(server.name, style = MaterialTheme.typography.titleLarge)
                Icon(Icons.Filled.ArrowDropDown, stringResource(R.string.switch_server))
            }
        },
        actions = {
            // Veraltete Zahlen erscheinen nicht als Abzeichen.
            val count = unread.takeUnless(Section<*>::isStale)?.data?.total ?: 0
            val description = if (count > 0) stringResource(R.string.unread_count, count) else stringResource(R.string.notifications)
            IconButton(onNotifications, Modifier.semantics { contentDescription = description }) {
                BadgedBox({ if (count > 0) Badge { Text(count.toString()) } }) {
                    Icon(Icons.Outlined.Notifications, contentDescription = null)
                }
            }
        },
    )
}

@Composable
private fun CertificateDialog(failure: ApiFailure, viewModel: ServerViewModel, onClose: () -> Unit) {
    val (address, certificate) = when (failure) {
        is ApiFailure.CertificateChanged -> failure.address to failure.certificate
        is ApiFailure.CertificateUntrusted -> failure.address to failure.certificate
        else -> return
    }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.cert_title)) },
        text = {
            androidx.compose.foundation.layout.Column {
                Text(stringResource(if (failure is ApiFailure.CertificateChanged) R.string.cert_changed_text else R.string.cert_text))
                CertificateDetails(address, certificate)
            }
        },
        confirmButton = {
            TextButton({ viewModel.trustCertificate(address, certificate); onClose() }) { Text(stringResource(R.string.cert_trust)) }
        },
        dismissButton = { TextButton(onClose) { Text(stringResource(R.string.cancel)) } },
    )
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
    val state by viewModel.uiState.collectAsStateWithLifecycle()
    var browserMissing by remember { mutableIntStateOf(0) }

    val showsKey = state.step is io.github.phil1998n.raidboard.ui.state.AddServerUiState.Step.Key
    DisposableEffect(showsKey) {
        platform.protectScreen(showsKey)
        onDispose { platform.protectScreen(false) }
    }
    LaunchedEffect(state.finished) { if (state.finished) nav.popBackStack() }
    LaunchedEffect(browserMissing) { if (browserMissing > 0) snackbar.showSnackbar(noBrowser) }
    androidx.activity.compose.BackHandler(state.step != io.github.phil1998n.raidboard.ui.state.AddServerUiState.Step.Address) {
        viewModel.back()
    }
    AddServerScreen(
        state,
        AddServerActions(
            onAddress = viewModel::setAddress,
            onCheckAddress = viewModel::checkAddress,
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
            onBack = { viewModel.back() },
        ),
    )
}
