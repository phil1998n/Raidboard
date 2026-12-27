// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.web

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * Durchgang im Handy, durch den die Webansicht den Server erreicht. Er führt nur zu [host] und [serverPort], andere
 * Dienste auf demselben Server lehnt er ab. [connect] baut jede Verbindung auf, mit denselben Prüfungen wie für die
 * übrige App: Ohne HTTPS prüft die Webansicht selbst weder, wohin ein Name gerade zeigt, noch ob das Netz noch dasselbe
 * ist, und gäbe die root-Sitzung auch einem Proxy des WLANs. Mit HTTPS ([encrypted]) reicht er nur Tunnel durch, das
 * Zertifikat prüft die Webansicht. Jede App auf dem Handy kann hier anklopfen.
 */
class ServerGate(private val host: String, private val serverPort: Int, private val encrypted: Boolean, private val connect: () -> Socket) : Closeable {
    private val door = ServerSocket(0, 50, InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1)))
    private val open: MutableSet<Socket> = ConcurrentHashMap.newKeySet()
    private val threads = Executors.newCachedThreadPool { Thread(it, "web-gate").apply { isDaemon = true } }
    val port: Int get() = door.localPort

    init {
        run {
            while (!door.isClosed) {
                val client = try {
                    door.accept()
                } catch (_: SocketException) {
                    break
                }
                run { client.keep { serve(it) } }
            }
        }
    }

    override fun close() {
        door.close()
        open.forEach { it.quietly() }
        threads.shutdownNow()
    }

    private fun run(work: () -> Unit) {
        try {
            threads.execute {
                try {
                    work()
                } catch (_: IOException) {
                    // Ohne Antwort zeigt die Webansicht, dass die Seite nicht zu erreichen ist.
                }
            }
        } catch (_: RejectedExecutionException) {
        }
    }

    private fun Socket.quietly() = try {
        close()
    } catch (_: IOException) {
    }

    private inline fun Socket.keep(work: (Socket) -> Unit) {
        open += this
        try {
            if (!door.isClosed) work(this)
        } finally {
            quietly()
            open -= this
        }
    }

    private fun serve(client: Socket) {
        client.soTimeout = HEAD_TIMEOUT
        val input = BufferedInputStream(client.getInputStream())
        val lines = readHead(input)?.split("\r\n") ?: return
        val (method, target, version) = lines.first().split(' ').takeIf { it.size == 3 } ?: return
        client.soTimeout = 0
        val tunnel = method == "CONNECT"
        if (encrypted && !tunnel) return
        // Für HTTPS und WebSockets verlangt die Webansicht einen Tunnel, alles andere kommt mit der ganzen Adresse.
        val url = (if (tunnel) "http://$target" else target).toHttpUrlOrNull()?.takeIf { !it.isHttps && it.port == serverPort && it.host.equals(host, ignoreCase = true) } ?: return
        connect().keep { server ->
            val answer = BufferedInputStream(server.getInputStream())
            if (tunnel) client.getOutputStream().write("HTTP/1.1 200 OK\r\n\r\n".toByteArray())
            else {
                val path = url.encodedPath + url.encodedQuery?.let { "?$it" }.orEmpty()
                server.getOutputStream().write(closing("$method $path $version", lines.drop(1)))
            }
            run {
                pump(input, server.getOutputStream())
                server.shutdownOutput()
            }
            if (!tunnel) do {
                val head = readHead(answer)?.split("\r\n") ?: return
                val interim = head.first().substringAfter(' ').startsWith('1')
                client.getOutputStream().write(if (interim) (head.joinToString("\r\n") + END).bytes() else closing(head.first(), head.drop(1)))
            } while (interim)
            pump(answer, client.getOutputStream())
        }
    }

    /** Eine Anfrage je Verbindung, sonst ginge die nächste ungeprüft über dieselbe. */
    private fun closing(first: String, headers: List<String>) =
        ((listOf(first) + headers.filter { it.substringBefore(':').trim().lowercase() !in HOP_BY_HOP } + "Connection: close").joinToString("\r\n") + END).bytes()

    private fun String.bytes() = toByteArray(Charsets.ISO_8859_1)

    private fun pump(from: InputStream, to: OutputStream) {
        val buffer = ByteArray(16 * 1024)
        while (true) {
            val count = from.read(buffer)
            if (count < 0) return
            to.write(buffer, 0, count)
        }
    }

    /** Alles bis zur ersten Leerzeile, ohne sie. `null`, wenn sie nicht kommt. */
    private fun readHead(input: InputStream): String? {
        val head = ByteArrayOutputStream()
        var matched = 0
        while (head.size() < MAX_HEAD) {
            val next = input.read()
            if (next < 0) return null
            head.write(next)
            matched = if (next == END[matched].code) matched + 1 else if (next == END[0].code) 1 else 0
            if (matched == END.length) return head.toString("ISO-8859-1").dropLast(END.length)
        }
        return null
    }

    private companion object {
        const val END = "\r\n\r\n"
        const val MAX_HEAD = 128 * 1024
        const val HEAD_TIMEOUT = 30_000
        val HOP_BY_HOP = setOf("connection", "keep-alive", "proxy-connection", "proxy-authorization")
    }
}
