// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.api

/** Version der Unraid-API, etwa `4.37.16+abc123`. */
data class ApiVersion(val major: Int, val minor: Int, val patch: Int) : Comparable<ApiVersion> {
    override fun compareTo(other: ApiVersion) =
        compareValuesBy(this, other, ApiVersion::major, ApiVersion::minor, ApiVersion::patch)

    companion object {
        /** Ab hier weckt die Temperaturabfrage keine schlafenden Platten mehr (unraid/api#2017). */
        val SAFE_TEMPERATURES = ApiVersion(4, 37, 6)

        fun parse(text: String?): ApiVersion? {
            val match = Regex("""^v?(\d+)\.(\d+)\.(\d+)""").find(text?.trim().orEmpty()) ?: return null
            val (major, minor, patch) = match.destructured
            return runCatching { ApiVersion(major.toInt(), minor.toInt(), patch.toInt()) }.getOrNull()
        }
    }
}
