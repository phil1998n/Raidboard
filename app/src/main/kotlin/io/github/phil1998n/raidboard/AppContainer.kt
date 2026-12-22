// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.app.Application
import android.net.ConnectivityManager
import android.net.Network
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.data.net.ServerProbe
import io.github.phil1998n.raidboard.data.store.AppStore
import io.github.phil1998n.raidboard.data.store.KeystoreCipher
import io.github.phil1998n.raidboard.data.store.SecretCipher
import java.io.File
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/** Hält die langlebigen Teile der App zusammen. */
class AppContainer(directory: File, cipher: SecretCipher) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val current = MutableStateFlow<ServerConnection?>(null)

    private val networkCounter = AtomicInteger()
    val networkGeneration: () -> Int = networkCounter::get

    val store = AppStore(File(directory, "servers.json"), cipher)
    val probe = ServerProbe()
    val connection: StateFlow<ServerConnection?> = current.asStateFlow()

    init {
        scope.launch { store.load() }
        scope.launch {
            store.data.filterNotNull().map { it.activeServer }.distinctUntilChanged().collect { server ->
                val old = current.value
                val next = server?.let {
                    ServerConnection(
                        it, scope, isViewOnly = { store.data.value?.viewOnly != false }, networkGeneration, passwords = store.passwords(it.id),
                    )
                }
                current.value = next
                if (old != null) launch { old.closeWhenIdle() }
            }
        }
    }

    fun watchNetwork(connectivity: ConnectivityManager) {
        connectivity.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                networkCounter.incrementAndGet()
            }
        })
    }
}

class RaidboardApplication : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(noBackupFilesDir, KeystoreCipher())
        container.watchNetwork(getSystemService(ConnectivityManager::class.java))
    }
}
