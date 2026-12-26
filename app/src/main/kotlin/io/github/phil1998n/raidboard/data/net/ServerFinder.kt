// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.net

import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import java.net.Inet4Address
import java.net.InetAddress
import kotlin.coroutines.resume
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Ein Server, der sich im Netz meldet. Das kann jedes Gerät von sich behaupten. Deshalb ist es nur ein Vorschlag für das
 * Adressfeld, und danach folgen dieselben Prüfungen wie bei einer getippten Adresse.
 */
data class FoundServer(val name: String, val address: String)

fun interface ServerFinder {
    /** Sucht, solange jemand zuhört. */
    fun search(): Flow<List<FoundServer>>
}

class NetworkServerFinder(private val nsd: NsdManager) : ServerFinder {
    override fun search(): Flow<List<FoundServer>> = callbackFlow {
        val names = Channel<Pair<NsdServiceInfo, Boolean>>(Channel.BUFFERED)
        val found = linkedMapOf<String, FoundServer>()
        launch {
            // Android löst auf älteren Geräten immer nur einen Namen zur Zeit auf.
            for ((service, isThere) in names) {
                val key = service.serviceName.orEmpty()
                val server = if (isThere && (key in found || found.size < MOST)) withTimeoutOrNull(LONGEST) { resolve(service) } else null
                if (server != null) found[key] = server else if (!isThere) found -= key
                send(found.values.distinctBy { it.address })
            }
        }
        val listener = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(service: NsdServiceInfo) {
                names.trySend(service to true)
            }

            override fun onServiceLost(service: NsdServiceInfo) {
                names.trySend(service to false)
            }

            override fun onDiscoveryStarted(type: String) = Unit
            override fun onDiscoveryStopped(type: String) = Unit
            override fun onStartDiscoveryFailed(type: String, code: Int) = Unit
            override fun onStopDiscoveryFailed(type: String, code: Int) = Unit
        }
        val started = runCatching { nsd.discoverServices(TYPE, NsdManager.PROTOCOL_DNS_SD, listener) }.isSuccess
        awaitClose { if (started) runCatching { nsd.stopServiceDiscovery(listener) } }
    }.conflate()

    @Suppress("DEPRECATION")
    private suspend fun resolve(service: NsdServiceInfo): FoundServer? = suspendCancellableCoroutine { continuation ->
        val listener = object : NsdManager.ResolveListener {
            override fun onServiceResolved(info: NsdServiceInfo) {
                val https = info.attributes["https"]?.decodeToString() == "1"
                if (continuation.isActive) continuation.resume(foundServer(info.serviceName.orEmpty(), info.host, info.port, https))
            }

            override fun onResolveFailed(info: NsdServiceInfo, code: Int) {
                if (continuation.isActive) continuation.resume(null)
            }
        }
        runCatching { nsd.resolveService(service, listener) }.onFailure { if (continuation.isActive) continuation.resume(null) }
    }

    private companion object {
        const val TYPE = "_raidboard._tcp"
        const val MOST = 10
        val LONGEST = 10.seconds
    }
}

/** `null` bei einer Adresse außerhalb des eigenen Netzes. Unraid ist über IPv4 am sichersten zu erreichen, andere Adressen bleiben außen vor. */
internal fun foundServer(name: String, host: InetAddress?, port: Int, https: Boolean): FoundServer? {
    if (host !is Inet4Address || !host.isSiteLocalAddress || port !in 1..65535) return null
    val scheme = if (https) "https" else "http"
    val url = ServerUrl.candidates("$scheme://${host.hostAddress}:$port").firstOrNull() ?: return null
    return FoundServer(name.filterNot { it.isISOControl() || Character.getType(it) == Character.FORMAT.toInt() }.trim().take(40).ifEmpty { url.substringAfter("://") }, url)
}
