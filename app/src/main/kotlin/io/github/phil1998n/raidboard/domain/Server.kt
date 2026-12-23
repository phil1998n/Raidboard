// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

data class ServerAddress(
    /** Basisadresse ohne Schrägstrich am Ende, etwa `https://tower.local`. */
    val url: String,
    /** SHA-256 des Zertifikats, dem ausdrücklich vertraut wurde. */
    val pinnedCertificate: String? = null,
) {
    val isEncrypted: Boolean get() = url.startsWith("https://", ignoreCase = true)
}

data class Server(
    val id: String,
    val name: String,
    val local: ServerAddress,
    val remote: ServerAddress? = null,
    /** `null`, wenn der Schlüssel auf diesem Gerät nicht mehr entschlüsselt werden kann. */
    val apiKey: String?,
) {
    val isDemo: Boolean get() = id == DEMO_ID
    val addresses: List<ServerAddress> get() = listOfNotNull(local, remote)

    // Der Schlüssel darf nie in Protokollen oder Fehlertexten landen.
    override fun toString(): String = "Server(id=$id, name=$name)"

    companion object {
        const val DEMO_ID = "demo"
        fun demo() = Server(DEMO_ID, "Demo-Tower", ServerAddress("https://demo.invalid"), apiKey = "")
    }
}
