// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.ssh

import java.io.ByteArrayOutputStream
import java.time.Instant
import java.time.format.DateTimeParseException

data class LogEntry(
    /** Laufende Nummer, bleibt beim Nachrücken gleich. */
    val number: Long,
    val at: Instant?,
    val text: String,
    val level: Level,
) {
    enum class Level { NORMAL, WARNING, ERROR }
}

/**
 * Zerlegt die Ausgabe von `docker logs --timestamps` in Zeilen und behält die neuesten. Für das vollständige Log gibt
 * es das Speichern in eine Datei, sonst wäre bei gesprächigen Containern bald der Arbeitsspeicher voll.
 */
class LogBuffer(private val maxLines: Int = 20_000, private val maxCharacters: Int = 4_000_000) {
    private val lines = ArrayDeque<LogEntry>()
    private var characters = 0
    private var next = 0L
    private val open = ByteArrayOutputStream()

    /** Darf mitten in einer Zeile und sogar mitten in einem Zeichen enden. */
    @Synchronized fun add(bytes: ByteArray, count: Int) {
        for (index in 0 until count) {
            val byte = bytes[index]
            if (byte == NEWLINE) finishLine() else if (open.size() < MAX_LINE) open.write(byte.toInt())
        }
    }

    @Synchronized fun finish() {
        if (open.size() > 0) finishLine()
    }

    @Synchronized fun snapshot(): List<LogEntry> = lines.toList()

    private fun finishLine() {
        // Fortschrittsanzeigen überschreiben ihre Zeile mit \r. Es zählt, was zuletzt dastand.
        val line = open.toString("UTF-8").replace(CONTROL, "").trimEnd('\r').let { whole ->
            val rewritten = whole.substringAfterLast('\r')
            // Der Zeitstempel steht nur am Anfang der ganzen Zeile.
            if (rewritten.length == whole.length) whole else (timeIn(whole)?.let { "$it " } ?: "") + rewritten
        }.filterNot { it.isISOControl() && it != '\t' }
        open.reset()
        val stamp = timeIn(line)
        val at = stamp?.let {
            try {
                Instant.parse(it)
            } catch (_: DateTimeParseException) {
                null
            }
        }
        val text = if (at == null) line else line.substring(stamp.length).removePrefix(" ")
        lines += LogEntry(next++, at, text, levelOf(text))
        characters += text.length
        while (lines.size > maxLines || characters > maxCharacters) characters -= lines.removeFirst().text.length
    }

    private fun timeIn(line: String) = TIME.find(line)?.value

    private fun levelOf(text: String) = when {
        ERROR.containsMatchIn(text) -> LogEntry.Level.ERROR
        WARNING.containsMatchIn(text) -> LogEntry.Level.WARNING
        else -> LogEntry.Level.NORMAL
    }

    private companion object {
        const val NEWLINE = '\n'.code.toByte()
        const val MAX_LINE = 16_000
        val TIME = Regex("^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\d(\\.\\d+)?Z(?= |$)")
        /** Farben und andere Steuerfolgen des Terminals. */
        val CONTROL = Regex("\u001B(\\[[0-?]*[ -/]*[@-~]|\\][^\u0007\u001B]*(\u0007|\u001B\\\\)?|[()][0-9A-Za-z]|[@-Z\\\\^_=>78])")
        // Am Wortende zählen auch „IOException“ und „TypeError“, „terror“ nicht. „0 errors“ ist eine gute Nachricht.
        val ERROR = Regex("(?<!\\b(no|0) )(\\b(error|exception|fatal|critical|panic)|(?-i:[A-Za-z](Error|Exception)))s?\\b(?!=(0|null|none|\"\"))|\\[(E|ERR|F)\\]|\\b(ERR|CRIT)\\b", RegexOption.IGNORE_CASE)
        val WARNING = Regex("\\bwarn(ing)?s?\\b|\\[(W|WRN)\\]|\\bWRN\\b", RegexOption.IGNORE_CASE)
    }
}
