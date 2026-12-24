// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.background

import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.NetworkCapabilities
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.security.MessageDigest

/**
 * Erkennt das Netz wieder, in dem ein Server zuletzt geantwortet hat, ohne Standortfreigabe für den WLAN-Namen.
 * Das ist nur eine zweite Hürde: Router mit Werkseinstellung können sich gleichen. Deshalb sind Abfragen über
 * http im Hintergrund ab Werk aus.
 */
class HomeNetwork(private val connectivity: ConnectivityManager) {
    /** `null` bei Mobilfunk, unbekannter Netzart und ohne Netz. */
    fun fingerprint(salt: String): String? {
        val active = connectivity.activeNetwork ?: return null
        if (connectivity.getNetworkCapabilities(active)?.isLocal() != true) return null
        @Suppress("DEPRECATION")
        val networks = connectivity.allNetworks.mapNotNull { network -> connectivity.getNetworkCapabilities(network)?.let { network to it } }
        // Auch bei aktivem VPN zählt das WLAN darunter: Am VPN allein sähe ein fremdes WLAN aus wie das eigene.
        val (vpns, others) = networks.partition { (_, capabilities) -> capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN) }
        val parts = others.filter { (_, capabilities) -> capabilities.isLocal() }
            .mapNotNull { (network, _) -> connectivity.getLinkProperties(network)?.let(::describe) }
            .filter { it.isNotEmpty() }.sorted()
        if (parts.isEmpty()) return null
        // Was durch das VPN erreicht wurde, sagt nichts über dasselbe WLAN ohne VPN.
        val tunnel = if (vpns.isEmpty()) "" else "vpn|"
        return MessageDigest.getInstance("SHA-256").digest((salt + tunnel + parts.joinToString("|")).toByteArray()).joinToString("") { "%02x".format(it) }
    }

    /** Kennung der aktuellen Verbindung. Schon ein Neuverbinden mit demselben WLAN ändert sie. */
    val connection: Long? get() = connectivity.activeNetwork?.networkHandle

    private fun NetworkCapabilities.isLocal() = !hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) &&
        (hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
}

/** Gateways, Adressbereiche, DNS und Suchdomain. Leer, wenn kein Gateway bekannt ist. */
internal fun describe(link: LinkProperties): String {
    val gateways = link.routes.filter { it.isDefaultRoute }.mapNotNull { it.gateway?.plain() }
    if (gateways.isEmpty()) return ""
    val ranges = link.linkAddresses.mapNotNull { linked ->
        val address = linked.address
        // Von IPv6 nur das feste ULA-Präfix des Routers. Öffentliche Präfixe wechseln oft täglich.
        if (address is Inet4Address || address is Inet6Address && address.isUniqueLocal()) prefix(address, linked.prefixLength) else null
    }
    val dns = link.dnsServers.filter { it is Inet4Address && it.isSiteLocalAddress || it is Inet6Address && it.isUniqueLocal() }.map { it.plain() }
    return listOf(gateways, ranges, dns, listOf(link.domains.orEmpty())).joinToString(";") { part -> part.distinct().sorted().joinToString(",") }
}

private fun Inet6Address.isUniqueLocal() = (address[0].toInt() and 0xFE) == 0xFC

private fun InetAddress.plain() = hostAddress.orEmpty().substringBefore('%')

private fun prefix(address: InetAddress, length: Int): String {
    val bytes = address.address
    val masked = ByteArray(bytes.size) { index ->
        val bits = (length - index * 8).coerceIn(0, 8)
        (bytes[index].toInt() and (0xFF shl (8 - bits))).toByte()
    }
    return InetAddress.getByAddress(masked).plain() + "/" + length
}
