// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

import androidx.annotation.Keep
import java.io.OutputStream

/** SSH-Zugang eines Servers. */
data class SshSettings(
    val port: Int = 22,
    /** Bestätigter Hostschlüssel als "Art Base64". */
    val hostKey: String? = null,
    /** Der Schlüssel dieses Handys ist auf dem Server eingetragen, ein Passwort ist nicht mehr nötig. */
    val keyInstalled: Boolean = false,
)

/** Was ein Terminal zeigt. Bewusst kein freier Befehl: Das Ziel kommt aus der Navigation. */
data class TerminalTarget(val kind: Kind, val container: String? = null) {
    /** Navigation sucht die Klasse zur Laufzeit beim Namen, beim Verkleinern darf er sich nicht ändern. */
    @Keep
    enum class Kind { SERVER, CONTAINER_SHELL, CONTAINER_LOG }

    init {
        require(if (kind == Kind.SERVER) container == null else container != null && CONTAINER_NAME.matches(container)) { "invalid target" }
    }

    /** `null`: normale Anmeldung am Server. */
    val command: String? get() = when (kind) {
        Kind.SERVER -> null
        Kind.CONTAINER_SHELL -> "docker exec -it -e TERM=xterm-256color $container sh -c 'command -v bash >/dev/null 2>&1 && exec bash || exec sh'"
        Kind.CONTAINER_LOG -> "docker logs --timestamps --tail $LOG_TAIL --follow $container"
    }

    /** Alles, was Docker noch hat, zum Speichern in eine Datei. */
    val exportCommand: String? get() = if (kind == Kind.CONTAINER_LOG) "docker logs --timestamps $container 2>&1" else null

    companion object {
        /** So erlaubt es Docker. Damit kann ein Name keinen Befehl einschleusen. */
        val CONTAINER_NAME = Regex("[A-Za-z0-9][A-Za-z0-9_.-]*")
        const val LOG_TAIL = 5000
    }
}

sealed interface TerminalLogin {
    /** Mit dem Schlüssel dieses Handys. */
    data object Key : TerminalLogin
    /** [installKey] trägt danach den Schlüssel dieses Handys auf dem Server ein. Das Passwort wird nie gespeichert. */
    class Password(val password: String, val installKey: Boolean) : TerminalLogin
}

/** Terminal und Dateien auf dem Server. Funktionen werfen bei Fehlern [SshFailure]. */
interface TerminalAccess {
    suspend fun settings(): SshSettings
    suspend fun setPort(port: Int)

    /** Nur nach ausdrücklicher Bestätigung des Fingerabdrucks. */
    suspend fun confirmHostKey(hostKey: String)
    suspend fun open(login: TerminalLogin, target: TerminalTarget, columns: Int, rows: Int): TerminalSession
    suspend fun openFiles(login: TerminalLogin): FileSession

    /** Löscht den Schlüssel auf dem Handy immer. `false`, wenn er auf dem Server stehen blieb. */
    suspend fun forgetKey(): Boolean
}

interface TerminalSession {
    /** Liest bis zum Ende der Sitzung. */
    suspend fun read(onData: (ByteArray, Int) -> Unit)
    suspend fun write(bytes: ByteArray)
    suspend fun resize(columns: Int, rows: Int)

    /** Rückgabewert, sobald [read] zu Ende ist. `null`, wenn die Verbindung abriss. */
    suspend fun exitStatus(): Int? = null

    /** Schreibt das vollständige Log neben der laufenden Sitzung nach [target]. `false`, wenn der Server es nicht ganz liefert. */
    suspend fun export(target: OutputStream): Boolean = false
    suspend fun close()
}

sealed class SshFailure(message: String? = null) : Exception(message) {
    class Unreachable : SshFailure()
    /** Das Gerät antwortet, aber nicht auf diesem Port. Meist ist SSH in Unraid ausgeschaltet. */
    class Refused : SshFailure()
    class HostKeyUnknown(val hostKey: String, val fingerprint: String) : SshFailure()
    class HostKeyChanged(val hostKey: String, val fingerprint: String) : SshFailure()
    class Rejected : SshFailure()
    class Incompatible : SshFailure()
    /** In den Einstellungen ist "Nur ansehen" an. */
    class ViewOnly : SshFailure()
    class Other(val detail: String) : SshFailure(detail)
}
