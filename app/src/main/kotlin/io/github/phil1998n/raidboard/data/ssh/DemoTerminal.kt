// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.ssh

import io.github.phil1998n.raidboard.domain.FileSession
import io.github.phil1998n.raidboard.domain.SshFailure
import io.github.phil1998n.raidboard.domain.SshSettings
import io.github.phil1998n.raidboard.domain.TerminalAccess
import io.github.phil1998n.raidboard.domain.TerminalLogin
import io.github.phil1998n.raidboard.domain.TerminalSession
import io.github.phil1998n.raidboard.domain.TerminalTarget
import java.io.OutputStream
import java.time.Instant
import kotlinx.coroutines.channels.Channel

/** Nachgestelltes Terminal des Demo-Servers. Führt nichts aus und verbindet sich nirgendwohin. */
class DemoTerminalAccess(private val isViewOnly: () -> Boolean) : TerminalAccess {
    override suspend fun settings() = SshSettings(hostKey = "demo", keyInstalled = true)
    override suspend fun setPort(port: Int) = Unit
    override suspend fun confirmHostKey(hostKey: String) = Unit
    override suspend fun forgetKey() = true
    override suspend fun open(login: TerminalLogin, target: TerminalTarget, columns: Int, rows: Int): TerminalSession {
        if (isViewOnly()) throw SshFailure.ViewOnly()
        return DemoTerminal(target)
    }

    private val files = DemoFiles()
    override suspend fun openFiles(login: TerminalLogin): FileSession {
        if (isViewOnly()) throw SshFailure.ViewOnly()
        return files
    }
}

private class DemoTerminal(private val target: TerminalTarget) : TerminalSession {
    private val output = Channel<String>(Channel.UNLIMITED)
    private val line = StringBuilder()
    private val prompt = if (target.kind == TerminalTarget.Kind.SERVER) "root@Demo-Tower:~# " else "root@${target.container}:/# "

    init {
        if (target.kind == TerminalTarget.Kind.CONTAINER_LOG) {
            lines().forEach { output.trySend("$it\r\n") }
        } else {
            output.trySend("Raidboard demo: nothing here is real. Try: help\r\n$prompt")
        }
    }

    private fun lines(): List<String> {
        val start = Instant.now().minusSeconds(40 * 45)
        return List(40) {
            val text = when (it) {
                7, 23 -> "WARN  demo: cache is almost full (${88 + it / 7} %)"
                31 -> "ERROR demo: upstream did not answer within 5000 ms"
                else -> "INFO  demo: request ${it + 1} handled in ${20 + it * 3 % 41} ms"
            }
            "${start.plusSeconds(it * 45L)} $text"
        }
    }

    override suspend fun export(target: OutputStream): Boolean {
        target.write(lines().joinToString("\n", postfix = "\n").toByteArray())
        return true
    }

    override suspend fun read(onData: (ByteArray, Int) -> Unit) {
        for (text in output) text.toByteArray().let { onData(it, it.size) }
    }

    override suspend fun write(bytes: ByteArray) {
        if (target.kind == TerminalTarget.Kind.CONTAINER_LOG) return
        for (char in String(bytes)) when {
            char == '\r' || char == '\n' -> {
                val answer = answer(line.toString().trim())
                line.clear()
                if (answer == null) {
                    output.trySend("\r\n")
                    output.close()
                } else output.trySend("\r\n" + answer.lines().filter(String::isNotEmpty).joinToString("") { "$it\r\n" } + prompt)
            }
            char == '\u007f' || char == '\b' -> if (line.isNotEmpty()) {
                line.setLength(line.length - 1)
                output.trySend("\b \b")
            }
            char == '\u0003' -> {
                line.clear()
                output.trySend("^C\r\n$prompt")
            }
            !char.isISOControl() -> {
                line.append(char)
                output.trySend(char.toString())
            }
        }
    }

    private fun answer(command: String): String? = when (command) {
        "" -> ""
        "exit" -> null
        "help" -> "ls  uptime  docker ps  exit"
        "ls" -> "appdata  backup  media"
        "uptime" -> " 21:40:00 up 12 days,  4:02,  1 user,  load average: 0.42, 0.51, 0.48"
        "docker ps" -> "NAMES      STATUS\nplex       Up 12 days\nnextcloud  Up 12 days"
        else -> "sh: ${command.substringBefore(' ')}: command not found"
    }

    override suspend fun resize(columns: Int, rows: Int) = Unit
    override suspend fun close() {
        output.close()
    }
}
