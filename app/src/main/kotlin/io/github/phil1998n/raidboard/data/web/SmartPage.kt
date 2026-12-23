// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.web

import io.github.phil1998n.raidboard.domain.SmartAttribute
import io.github.phil1998n.raidboard.domain.SmartReport

private val ROW = Regex("<tr([^>]*)>(.*?)</tr>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
private val CELL = Regex("<td[^>]*>(.*?)</td>", setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL))
private val TAG = Regex("<[^>]*>")
private val SPACE = Regex("\\s+")

private fun plain(html: String) = html.replace(TAG, "").replace("&nbsp;", " ").replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&")
    .replace(SPACE, " ").trim().take(200)

/**
 * Liest die beiden Tabellen aus Unraids SmartInfo.php. [attributes] hat bei SATA zehn Spalten, sonst Strich, Name und
 * Wert. [identity] nennt Modell und Gesamturteil. Texte sind bis auf das Urteil immer englisch, das Urteil trägt eine Farbe.
 */
internal fun parseSmart(attributes: String, identity: String): SmartReport {
    val rows = ROW.findAll(identity).map { row -> CELL.findAll(row.groupValues[2]).map { it.groupValues[1] }.toList() }.filter { it.size == 2 }.toList()
    fun field(vararg names: String) = rows.firstOrNull { (title, _) -> names.any { plain(title).trimEnd(':').equals(it, ignoreCase = true) } }
        ?.let { (_, value) -> plain(value).ifEmpty { null } }
    val verdict = rows.firstOrNull { (title, _) -> plain(title).startsWith("SMART", ignoreCase = true) && "health" in title.lowercase() }?.get(1)
    return SmartReport(
        passed = when {
            verdict == null -> null
            "green-text" in verdict -> true
            "red-text" in verdict -> false
            else -> null
        },
        model = field("Device model", "Model number", "Product"),
        serial = field("Serial number"),
        firmware = field("Firmware version", "Revision"),
        attributes = ROW.findAll(attributes).mapNotNull { attribute(it.groupValues[1], it.groupValues[2]) }.toList(),
    )
}

private fun attribute(row: String, content: String): SmartAttribute? {
    val cells = CELL.findAll(content).map { plain(it.groupValues[1]) }.toList()
    val level = when {
        "alert" in row -> SmartAttribute.Level.CRITICAL
        "warn" in row -> SmartAttribute.Level.WARNING
        else -> SmartAttribute.Level.NORMAL
    }
    return when (cells.size) {
        10 -> SmartAttribute(
            cells[0].toIntOrNull(), cells[1], cells[9], cells[3].toIntOrNull(), cells[4].toIntOrNull(), cells[5].toIntOrNull(),
            // Unraid rechnet einen gerade ausfallenden Wert nicht immer zu den auffälligen.
            if (cells[8].replace(' ', '_').contains("failing_now", ignoreCase = true)) SmartAttribute.Level.CRITICAL else level,
        )
        3 -> SmartAttribute(null, cells[1], cells[2], level = level)
        else -> null
    }
}

private val MOVER_BUTTON = Regex("<input\\b[^>]*\\bname=[\"']cmdStartMover[\"'][^>]*>", RegexOption.IGNORE_CASE)

/** Unraid sperrt den Knopf auf der Seite zum Mover, solange er läuft. `null`, wenn es ihn nicht gibt. */
internal fun parseMoverRunning(page: String): Boolean? =
    MOVER_BUTTON.find(page)?.value?.let { Regex("\\bdisabled\\b", RegexOption.IGNORE_CASE).containsMatchIn(it) }
