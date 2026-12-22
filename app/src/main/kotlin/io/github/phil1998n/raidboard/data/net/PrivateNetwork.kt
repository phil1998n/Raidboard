// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.net

import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.UnknownHostException
import okhttp3.Dns

/** Das Ziel liegt im Internet, die Verbindung wäre aber unverschlüsselt. */
class PublicAddressException(host: String) : UnknownHostException(host)

/** Heimnetz, Gerät selbst oder VPN wie Tailscale (100.64.0.0/10). */
internal fun InetAddress.isPrivate(): Boolean {
    if (isLoopbackAddress || isSiteLocalAddress || isLinkLocalAddress) return true
    val bytes = address
    return when (this) {
        is Inet4Address -> bytes[0] == 100.toByte() && (bytes[1].toInt() and 0xC0) == 64
        is Inet6Address -> (bytes[0].toInt() and 0xFE) == 0xFC
        else -> false
    }
}

/**
 * Löst Namen nur zu privaten Adressen auf. Geprüft wird die Adresse, mit der wirklich verbunden wird,
 * nicht der Name: So gelten auch eigene Domains im Heimnetz, aber nie derselbe Name im Internet.
 */
internal class PrivateOnlyDns(private val dns: Dns = Dns.SYSTEM) : Dns {
    override fun lookup(hostname: String): List<InetAddress> =
        dns.lookup(hostname).filter(InetAddress::isPrivate).ifEmpty { throw PublicAddressException(hostname) }
}
