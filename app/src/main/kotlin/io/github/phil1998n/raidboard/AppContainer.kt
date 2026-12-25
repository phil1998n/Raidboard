// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.app.Application
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.Uri
import android.net.nsd.NsdManager
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.net.LocalWaker
import io.github.phil1998n.raidboard.data.net.NetworkGeneration
import io.github.phil1998n.raidboard.data.net.NetworkServerFinder
import io.github.phil1998n.raidboard.data.net.ServerFinder
import io.github.phil1998n.raidboard.data.net.ServerProbe
import io.github.phil1998n.raidboard.data.net.Waker
import io.github.phil1998n.raidboard.data.ssh.DemoTerminalAccess
import io.github.phil1998n.raidboard.data.ssh.KeystoreSshKeys
import io.github.phil1998n.raidboard.data.ssh.SshAccess
import io.github.phil1998n.raidboard.data.ssh.SshKeys
import io.github.phil1998n.raidboard.data.store.AppStore
import io.github.phil1998n.raidboard.data.store.KeystoreCipher
import io.github.phil1998n.raidboard.data.store.LastSeen
import io.github.phil1998n.raidboard.data.store.SecretCipher
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.push.Push
import io.github.phil1998n.raidboard.push.PushStore
import io.github.phil1998n.raidboard.transfer.SharedCopies
import io.github.phil1998n.raidboard.transfer.Transfers
import io.github.phil1998n.raidboard.watch.WatchStore
import io.github.phil1998n.raidboard.watch.Watcher
import io.github.phil1998n.raidboard.widget.WidgetStore
import io.github.phil1998n.raidboard.widget.Widgets
import io.github.phil1998n.raidboard.work.ContainerUpdates
import io.github.phil1998n.raidboard.work.OngoingWork
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Hält die langlebigen Teile der App zusammen. */
class AppContainer(directory: File, cipher: SecretCipher, private val sshKeys: SshKeys = KeystoreSshKeys()) {
    /** Überlebt jeden Bildschirm. */
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val current = MutableStateFlow<ServerConnection?>(null)

    private val networks = NetworkGeneration()
    /** Zählt bei jedem neuen Netz weiter. */
    val network: StateFlow<Int> = networks.changes
    val networkGeneration: () -> Int = networks::current

    val store = AppStore(File(directory, "servers.json"), cipher)
    val lastSeen = LastSeen(File(directory, "last-seen"), cipher)
    val probe = ServerProbe()
    /** Ohne Android gibt es kein Netz, in das ein Paket gehen könnte. */
    var waker = Waker { false }
    /** Sofortmeldungen gibt es nur mit Android. */
    var push: Push? = null
    /** Sucht Server im Heimnetz, die sich über das Plugin bemerkbar machen. */
    var finder: ServerFinder = ServerFinder { flowOf(emptyList()) }
    val connection: StateFlow<ServerConnection?> = current.asStateFlow()

    init {
        scope.launch {
            // Zuerst, damit schon das erste Bild die letzten Werte zeigt.
            lastSeen.load()
            store.load()
        }
        scope.launch {
            store.data.filterNotNull().map { it.activeServer }.distinctUntilChanged().collect { server ->
                val old = current.value
                val next = server?.let(::connect)
                current.value = next
                if (old != null) launch { old.closeWhenIdle() }
            }
        }
    }

    private fun connect(server: Server): ServerConnection {
        val isViewOnly = { store.data.value?.viewOnly != false }
        return ServerConnection(
            server, scope, isViewOnly, networkGeneration, passwords = store.passwords(server.id),
            terminal = if (server.isDemo) DemoTerminalAccess(isViewOnly) else SshAccess(server, store.sshSettings(server.id), sshKeys, isViewOnly = isViewOnly),
            onUpdatesChecked = { store.setUpdatesChecked(server.id, it) },
            onAction = { action, result -> updates.report(server, action, result) },
        )
    }

    /** Hoch- und Herunterladen im Dateimanager. */
    val transfers = Transfers(scope) { store.data.value?.viewOnly != false }
    val updates = ContainerUpdates()

    private val sharedFiles = MutableStateFlow<List<Uri>?>(null)
    /** Von einer anderen App geteilt und noch ohne Ziel. */
    val filesToUpload: StateFlow<List<Uri>?> = sharedFiles.asStateFlow()

    fun uploadLater(files: List<Uri>?) {
        sharedFiles.value = files
    }

    private val notificationsWish = MutableStateFlow<String?>(null)
    /** Server, dessen Meldungen nach dem Tipp auf eine Benachrichtigung aufgehen sollen. */
    val notificationsToOpen: StateFlow<String?> = notificationsWish.asStateFlow()

    fun openNotifications(serverId: String) {
        notificationsWish.value = serverId
    }

    fun notificationsOpened() {
        notificationsWish.value = null
    }

    suspend fun saveLastSeen() {
        lastSeen.save(store.data.value?.servers?.map { it.id }?.toSet() ?: return)
    }

    /** Entfernt mit dem Server auch den SSH-Schlüssel dieses Handys. */
    suspend fun removeServer(id: String) {
        transfers.cancelFor(id)
        store.removeServer(id)
        saveLastSeen()
        withContext(Dispatchers.IO) { runCatching { sshKeys.delete(id) } }
    }

    fun watchNetwork(connectivity: ConnectivityManager) = networks.watch(connectivity)
}

/**
 * Die Webansicht von Android legt auch Sitzungscookies auf der Platte ab. Beendet Android die App bei offener Seite,
 * bleibt das der root-Anmeldung liegen. Löscht nur Dateien, bevor eine Webansicht entsteht, und lädt sie dafür nicht.
 */
internal fun deleteWebViewData(data: File, cache: File) =
    listOf(File(data, "app_webview"), File(cache, "WebView"), File(cache, "org.chromium.android_webview")).forEach { it.deleteRecursively() }

class RaidboardApplication : Application() {
    lateinit var container: AppContainer
        private set
    lateinit var widgets: Widgets
        private set
    lateinit var watcher: Watcher
        private set
    lateinit var push: Push
        private set
    lateinit var work: OngoingWork
        private set

    override fun onCreate() {
        super.onCreate()
        deleteWebViewData(dataDir, cacheDir)
        val cipher = KeystoreCipher()
        container = AppContainer(noBackupFilesDir, cipher)
        val connectivity = getSystemService(ConnectivityManager::class.java)
        container.watchNetwork(connectivity)
        container.waker = LocalWaker(connectivity)
        widgets = Widgets(this, container, WidgetStore(File(noBackupFilesDir, "widgets.json")))
        widgets.watch()
        push = Push(this, container, PushStore(File(noBackupFilesDir, "push.json")), cipher)
        push.watch()
        container.push = push
        container.finder = NetworkServerFinder(getSystemService(NsdManager::class.java))
        watcher = Watcher(this, container, WatchStore(File(noBackupFilesDir, "watch.json")), push = { push })
        watcher.watch()
        // Was andere Apps daraus lesen durften, haben sie längst gelesen.
        container.scope.launch(Dispatchers.IO) { SharedCopies.clear(this@RaidboardApplication) }
        work = OngoingWork(this, container)
        work.watch()
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                push.launch { showWaiting() }
            }

            override fun onStop(owner: LifecycleOwner) {
                widgets.onAppLeft()
                watcher.onAppLeft()
                container.scope.launch { container.saveLastSeen() }
            }
        })
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        redrawWidgets()
    }

    /** Für Texte in einer anderen Sprache. */
    fun redrawWidgets() {
        widgets.launch { draw() }
    }
}
