// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.net

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import java.io.IOException
import java.net.ConnectException
import java.net.InetSocketAddress
import java.net.InetAddress
import java.net.Socket
import java.net.SocketAddress
import javax.net.SocketFactory
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/**
 * Zählt bei jedem Netzwechsel weiter. [current] fragt Android jedes Mal selbst: Die Benachrichtigung über ein neues Netz
 * kommt später als das Netz. Es zählt auch das WLAN unter einem VPN, denn dorthin geht, was nicht durch das VPN läuft.
 */
class NetworkGeneration {
    private data class Seen(val active: Long?, val local: Set<Long>)

    private val counter = MutableStateFlow(0)
    val changes: StateFlow<Int> = counter.asStateFlow()
    @Volatile private var connectivity: ConnectivityManager? = null
    private var seen: Seen? = null

    fun current(): Int {
        synchronized(this) {
            val now = connectivity?.look() ?: return counter.value
            if (seen != null && seen != now) counter.update { it + 1 }
            seen = now
        }
        return counter.value
    }

    fun watch(connectivity: ConnectivityManager) {
        this.connectivity = connectivity
        current()
        val callback = {
            object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    current()
                }

                override fun onLost(network: Network) {
                    current()
                }
            }
        }
        connectivity.registerDefaultNetworkCallback(callback())
        connectivity.registerNetworkCallback(
            NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET).build(), callback(),
        )
    }

    private fun ConnectivityManager.look(): Seen {
        @Suppress("DEPRECATION")
        val local = allNetworks.filter { network ->
            val found = getNetworkCapabilities(network) ?: return@filter false
            !found.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                (found.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || found.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
        }
        return Seen(activeNetwork?.networkHandle, local.map { it.networkHandle }.toSet())
    }
}

/** Seit der Prüfung der Adresse hat das Netz gewechselt. Dort kann jetzt ein anderes Gerät antworten. */
class NetworkChangedException : ConnectException("network changed")

/**
 * Verbindungen ohne TLS: nur zu privaten Adressen und nur, solange [stillValid] gilt. Geprüft wird beim Aufbau jeder
 * einzelnen, auch für WebSockets. Eine bestehende Verbindung führt nach einem Netzwechsel nie zu einem anderen Gerät.
 */
internal class PlainSocketFactory(private val stillValid: () -> Boolean) : SocketFactory() {
    override fun createSocket(): Socket = object : Socket() {
        override fun connect(endpoint: SocketAddress?, timeout: Int) {
            val target = endpoint as? InetSocketAddress
            if (target?.address?.isPrivate() != true) throw PublicAddressException(target?.hostString.orEmpty())
            check()
            super.connect(endpoint, timeout)
            // Der Wechsel kann auch während des Aufbaus gekommen sein.
            check()
        }

        private fun check() {
            if (stillValid()) return
            close()
            throw NetworkChangedException()
        }
    }

    /** Verbindet mit der ersten Adresse von [host], die antwortet. */
    fun connect(host: String, port: Int, timeoutMillis: Int): Socket {
        var failure: IOException? = null
        for (address in PrivateOnlyDns().lookup(host)) {
            val socket = createSocket()
            try {
                socket.connect(InetSocketAddress(address, port), timeoutMillis)
                return socket
            } catch (e: IOException) {
                socket.close()
                failure = failure ?: e
            }
        }
        throw failure ?: ConnectException(host)
    }

    override fun createSocket(host: String, port: Int): Socket = throw UnsupportedOperationException()
    override fun createSocket(host: String, port: Int, localHost: InetAddress, localPort: Int): Socket = throw UnsupportedOperationException()
    override fun createSocket(host: InetAddress, port: Int): Socket = throw UnsupportedOperationException()
    override fun createSocket(address: InetAddress, port: Int, localAddress: InetAddress, localPort: Int): Socket = throw UnsupportedOperationException()
}
