// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.net

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

object ServerUrl {
    /**
     * Macht aus einer Eingabe die zu prüfenden Basisadressen in Reihenfolge.
     * Ohne Schema wird zuerst HTTPS versucht. Leere Liste: Eingabe ist keine Adresse.
     */
    fun candidates(input: String): List<String> {
        val text = input.trim()
        if (text.isEmpty() || text.any(Char::isWhitespace)) return emptyList()
        val withScheme = when {
            text.startsWith("http://", ignoreCase = true) || text.startsWith("https://", ignoreCase = true) -> listOf(text)
            "://" in text -> emptyList()
            else -> listOf("https://$text", "http://$text")
        }
        return withScheme.mapNotNull { it.toHttpUrlOrNull()?.let(::baseOf) }
    }

    /** Schema, Host und Port ohne Pfad. Standardports fallen weg. */
    fun baseOf(url: HttpUrl): String {
        val host = if (':' in url.host) "[${url.host}]" else url.host
        val port = if (url.port == HttpUrl.defaultPort(url.scheme)) "" else ":${url.port}"
        return "${url.scheme}://$host$port"
    }
}
