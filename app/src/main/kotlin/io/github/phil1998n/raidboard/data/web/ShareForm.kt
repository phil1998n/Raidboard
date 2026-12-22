// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.web

import io.github.phil1998n.raidboard.domain.Allocation
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.ShareExport
import io.github.phil1998n.raidboard.domain.ShareSettings
import io.github.phil1998n.raidboard.domain.ShareSettings.Secondary

/*
 * Übersetzt zwischen shares.ini und sec.ini von Unraid und Raidboard. Feldnamen und Regeln folgen ShareEdit.page und
 * SecuritySMB.page aus Unraid 7.4.1.
 *
 * useCache: "no" = nur Array, "only" = nur Pool, "yes" = Pool, dann verschiebt der Mover auf den zweiten Speicher,
 * "prefer" = umgekehrte Richtung. Ein leerer cachePool2 steht dabei für das Array.
 */

private fun String.names() = split(',').map(String::trim).filter(String::isNotEmpty).toSet()

internal fun Map<String, String>.toShareSettings(): ShareSettings {
    fun value(key: String) = this[key].orEmpty()
    val mode = value("useCache")
    val pool = value("cachePool")
    val pool2 = value("cachePool2")
    val hasPool = mode != "no" && mode.isNotEmpty() && (pool + pool2).isNotEmpty()
    return ShareSettings(
        name = value("name"),
        comment = value("comment"),
        primaryPool = if (hasPool) pool.ifEmpty { pool2 } else null,
        secondary = when {
            !hasPool || mode == "only" -> Secondary.None
            pool.isEmpty() || pool2.isEmpty() -> Secondary.Array
            else -> Secondary.Pool(pool2)
        },
        moverToPrimary = hasPool && mode == "prefer",
        floorKilobytes = value("floor").toLongOrNull() ?: 0,
        // Ein unbekannter Wert würde beim Speichern ersetzt. Dann lieber gar nicht bearbeiten.
        allocation = Allocation.entries.firstOrNull { it.value == value("allocator").ifEmpty { "highwater" } } ?: throw ApiFailure.Unsupported("allocator"),
        splitLevel = value("splitLevel"),
        include = value("include").names(),
        exclude = value("exclude").names(),
    )
}

internal fun ShareSettings.toForm(isNew: Boolean): Map<String, String> = buildMap {
    put("shareNameOrig", if (isNew) "" else name)
    put("shareName", name)
    put("shareComment", comment)
    put("shareFloor", floorKilobytes.toString())
    put("shareCachePool", primaryPool.orEmpty())
    put("shareCachePool2", (secondary as? Secondary.Pool)?.name.orEmpty())
    put(
        "shareUseCache",
        when {
            primaryPool == null -> "no"
            secondary == Secondary.None -> "only"
            moverToPrimary -> "prefer"
            else -> "yes"
        },
    )
    put("shareAllocator", allocation.value)
    put("shareSplitLevel", splitLevel)
    put("shareInclude", include.joinToString(","))
    put("shareExclude", exclude.joinToString(","))
    if (isNew) put("shareCOW", "auto")
    put("cmdEditShare", if (isNew) "Add Share" else "Apply")
}

internal fun Map<String, String>.toShareExport() = ShareExport(
    mode = this["export"].orEmpty().ifEmpty { ShareExport.OFF },
    // Nie raten: Das nächste Speichern würde die Freigabe sonst für alle öffnen.
    security = ShareExport.Security.entries.firstOrNull { it.value == this["security"] } ?: throw ApiFailure.Unsupported("security"),
    caseSensitive = this["caseSensitive"].orEmpty().ifEmpty { "auto" },
    timeMachineLimit = this["volsizelimit"].orEmpty(),
)

internal fun ShareExport.toForm(name: String) = mapOf(
    "shareName" to name,
    "shareExport" to mode,
    "shareVolsizelimit" to timeMachineLimit,
    "shareCaseSensitive" to caseSensitive,
    "shareSecurity" to security.value,
    "changeShareSecurity" to "Apply",
)
