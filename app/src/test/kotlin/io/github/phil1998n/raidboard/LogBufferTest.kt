// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import io.github.phil1998n.raidboard.data.ssh.LogBuffer
import io.github.phil1998n.raidboard.data.ssh.LogEntry.Level
import java.time.Instant
import org.junit.Assert.*
import org.junit.Test

class LogBufferTest {
    private fun LogBuffer.add(text: String) = text.toByteArray().let { add(it, it.size) }
    private fun lines(text: String) = LogBuffer().apply { add(text); finish() }.snapshot()

    @Test fun readsTimesAndKeepsWhatHasNone() {
        val (first, second, third) = lines("2026-12-23T21:40:00.123456789Z eins\r\nohne Zeit\n2026-12-23T21:40:01Z \n")
        assertEquals(Instant.parse("2026-12-23T21:40:00.123456789Z") to "eins", first.at to first.text)
        assertEquals(null to "ohne Zeit", second.at to second.text)
        assertEquals("", third.text)
        assertNotNull(third.at)
    }

    @Test fun joinsLinesAndLettersThatArriveInPieces() {
        val buffer = LogBuffer()
        "Grüße\nzwei".toByteArray().forEach { buffer.add(byteArrayOf(it), 1) }
        assertEquals(listOf("Grüße"), buffer.snapshot().map { it.text })
        buffer.finish()
        assertEquals(listOf("Grüße", "zwei"), buffer.snapshot().map { it.text })
    }

    @Test fun dropsColoursAndOverwrittenProgress() {
        assertEquals("rot und normal", lines("\u001B[1;31mrot\u001B[0m und normal\n").single().text)
        assertEquals("Titel weg", lines("\u001B]0;Titel\u0007Titel weg\n").single().text)
        val progress = lines("2026-12-23T21:40:00Z 10 %\r50 %\r100 %\r\n").single()
        assertEquals("100 %", progress.text)
        assertNotNull(progress.at)
    }

    @Test fun keepsOnlyTheNewestLines() {
        val buffer = LogBuffer(maxLines = 3, maxCharacters = 1000)
        (1..5).forEach { buffer.add("$it\n") }
        assertEquals(listOf("3", "4", "5"), buffer.snapshot().map { it.text })
        assertEquals(listOf(2L, 3L, 4L), buffer.snapshot().map { it.number })
        buffer.add("x".repeat(100_000) + "\n")
        assertTrue(buffer.snapshot().sumOf { it.text.length } <= 20_000)
    }

    @Test fun spotsWarningsAndErrors() {
        listOf("ERROR: x", "[error] x", "java.io.IOException: x", "level=error msg=x", "FATAL x", "12:00 [E] x", "2 errors found").forEach { assertEquals(it, Level.ERROR, lines(it).single().level) }
        listOf("WARN x", "[warning] x", "level=warn", "[WRN] x").forEach { assertEquals(it, Level.WARNING, lines(it).single().level) }
        listOf("INFO x", "0 errors", "no errors", "error=null", "terror", "forewarned", "mirror ready").forEach { assertEquals(it, Level.NORMAL, lines(it).single().level) }
    }
}
