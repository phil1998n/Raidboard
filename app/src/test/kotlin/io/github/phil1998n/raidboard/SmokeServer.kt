// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import java.io.File
import java.net.InetAddress
import org.junit.Assume.assumeNotNull
import org.junit.Test

/**
 * Kein Test, sondern der nachgestellte Server für scripts/smoke-release.sh. Er läuft neben dem Emulator, damit auch
 * die verkleinerte App echte Antworten bekommt. SMOKE_SERVER nennt eine Datei: Sie enthält den Port, und der Server
 * läuft, bis sie gelöscht wird.
 */
class SmokeServer {
    @Test fun serve() {
        val path = System.getenv("SMOKE_SERVER")
        assumeNotNull(path)
        val file = File(path!!)
        FakeUnraid().use { unraid ->
            unraid.server.start(InetAddress.getByName("0.0.0.0"), 0)
            file.writeText(unraid.server.port.toString())
            while (file.exists()) Thread.sleep(500)
            println("SMOKE ${unraid.operations.toSet()}")
        }
    }
}
