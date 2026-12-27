// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

/** Hardware-Adresse einer Netzwerkkarte in der Schreibweise `aa:bb:cc:dd:ee:ff`. */
@JvmInline
value class MacAddress private constructor(private val text: String) {
    override fun toString() = text

    fun bytes() = ByteArray(6) { text.substring(it * 3, it * 3 + 2).toInt(16).toByte() }

    companion object {
        private val FORM = Regex("[0-9a-f]{12}|([0-9a-f]{2}([:-]))[0-9a-f]{2}(\\2[0-9a-f]{2}){4}")

        /** `null` bei Tippfehlern und bei Adressen, die zu keiner Karte gehören können. */
        fun parse(input: String): MacAddress? {
            val entered = input.trim().lowercase()
            if (!FORM.matches(entered)) return null
            val digits = entered.filter(Char::isLetterOrDigit)
            // Alles null oder eine Adresse für viele Empfänger.
            if (digits.all { it == '0' } || digits.substring(0, 2).toInt(16) and 1 == 1) return null
            return MacAddress(digits.chunked(2).joinToString(":"))
        }
    }
}

/** Womit sich ein Server wecken lässt. */
data class WakeSettings(
    val addresses: List<MacAddress> = emptyList(),
    /** Selbst eingetragen oder geleert. Dann ersetzt die App nichts mehr durch das, was der Server meldet. */
    val manual: Boolean = false,
)

/**
 * Karten, die den Server wecken können: der Anschluss, über den er im Netz hängt, und die Karten dahinter. Brücken und
 * Bündel tragen meist die Adresse der ersten Karte, bei mehreren weckt aber nur die passende.
 */
fun wakeAddresses(networks: List<NetworkInterface>): List<MacAddress> =
    networks.filter { it.address != null || Regex("eth\\d+").matches(it.name) }.filter { Regex("(br|bond|eth)\\d+").matches(it.name) }
        .mapNotNull { network -> network.mac?.let(MacAddress::parse) }.distinct().take(4)
