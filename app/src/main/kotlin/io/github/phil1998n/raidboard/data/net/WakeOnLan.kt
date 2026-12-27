// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.net

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import io.github.phil1998n.raidboard.domain.MacAddress
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Weckt Geräte im eigenen Netz. */
fun interface Waker {
    /** `false`, wenn das Handy in keinem WLAN oder LAN ist. Ob der Server aufwacht, zeigt sich erst danach. */
    suspend fun wake(addresses: List<MacAddress>): Boolean
}

/** Sechsmal FF, dann sechzehnmal die Adresse der Karte. */
internal fun magicPacket(address: MacAddress): ByteArray = ByteArray(6) { -1 } + (1..16).map { address.bytes() }.reduce(ByteArray::plus)

/** Adresse für alle Geräte im selben Netz. `null`, wenn das Netz zu klein dafür ist. */
internal fun broadcastOf(address: Inet4Address, prefixLength: Int): InetAddress? {
    if (prefixLength !in 1..30) return null
    val bytes = address.address
    return InetAddress.getByAddress(
        ByteArray(4) { index ->
            val hostBits = (32 - prefixLength - (3 - index) * 8).coerceIn(0, 8)
            (bytes[index].toInt() or ((1 shl hostBits) - 1)).toByte()
        },
    )
}

/** Schickt das Paket nur ins WLAN oder LAN, auch wenn gerade ein VPN oder das Mobilfunknetz Vorrang hat. */
class LocalWaker(private val connectivity: ConnectivityManager) : Waker {
    override suspend fun wake(addresses: List<MacAddress>): Boolean = withContext(Dispatchers.IO) {
        @Suppress("DEPRECATION")
        val local = connectivity.allNetworks.filter { network ->
            val capabilities = connectivity.getNetworkCapabilities(network) ?: return@filter false
            !capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
        }
        // Einzelne Pakete gehen im WLAN gern verloren.
        val sent = (0 until ROUNDS).map { round ->
            if (round > 0) delay(PAUSE_MILLIS)
            local.map { send(it, addresses) }.any { it }
        }
        sent.any { it }
    }

    private fun send(network: Network, addresses: List<MacAddress>): Boolean {
        val own = connectivity.getLinkProperties(network)?.linkAddresses.orEmpty()
            .mapNotNull { link -> (link.address as? Inet4Address)?.let { broadcastOf(it, link.prefixLength) } }
        val targets = (own + InetAddress.getByAddress(byteArrayOf(-1, -1, -1, -1))).distinct()
        return try {
            DatagramSocket().use { socket ->
                network.bindSocket(socket)
                socket.broadcast = true
                addresses.map(::magicPacket).flatMap { packet -> targets.flatMap { target -> PORTS.map { DatagramPacket(packet, packet.size, target, it) } } }
                    .map { packet -> runCatching { socket.send(packet) }.isSuccess }.any { it }
            }
        } catch (_: IOException) {
            false
        }
    }

    private companion object {
        const val ROUNDS = 3
        const val PAUSE_MILLIS = 200L
        /** Karten achten nur auf den Inhalt. Manche Router lassen aber nur einen dieser Ports durch. */
        val PORTS = listOf(9, 7)
    }
}
