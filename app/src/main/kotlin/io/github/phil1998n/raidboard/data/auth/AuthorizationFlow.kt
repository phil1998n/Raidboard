// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.auth

import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl

/**
 * Holt einen API-Schlüssel über die Freigabeseite der WebGUI.
 *
 * Unraid erlaubt als Rücksprungziel nur `https` oder `http://localhost`, kein eigenes App-Schema.
 * Deshalb lauscht die App während der Freigabe auf einem zufälligen Port, der nur auf dem Gerät erreichbar ist.
 */
class AuthorizationFlow(private val pageText: String) : AutoCloseable {
    private val state = ByteArray(24).also(SecureRandom()::nextBytes)
        .let { Base64.getUrlEncoder().withoutPadding().encodeToString(it) }
    private val sockets = openSockets()
    private val port = sockets.first().localPort
    private var donePageServed = false

    fun authorizationUrl(baseUrl: String, allowControl: Boolean): String = baseUrl.toHttpUrl().newBuilder()
        .addPathSegment("ApiKeyAuthorize")
        .addQueryParameter("name", "Raidboard")
        .addQueryParameter("description", "Raidboard for Android")
        .addQueryParameter("scopes", (READ_SCOPES + if (allowControl) CONTROL_SCOPES else emptyList()).joinToString(","))
        .addQueryParameter("redirect_uri", "http://localhost:$port/callback")
        .addQueryParameter("state", state)
        .build()
        .toString()

    /** Wartet auf den Schlüssel. Endet durch Abbruch der Coroutine oder [close]. */
    suspend fun awaitKey(): String = withContext(Dispatchers.IO) {
        var key: String? = null
        while (key == null) {
            ensureActive()
            key = acceptOnce()
        }
        // Der Browser holt noch die Abschlussseite, damit die Adresse mit dem Schlüssel nicht stehen bleibt.
        val deadline = System.nanoTime() + DONE_PAGE_NANOS
        while (!donePageServed && System.nanoTime() < deadline) {
            ensureActive()
            acceptOnce()
        }
        key
    }

    private fun acceptOnce(): String? {
        for (socket in sockets) {
            try {
                return socket.accept().use(::handle) ?: continue
            } catch (_: SocketTimeoutException) {
                // Nächsten Socket versuchen.
            } catch (e: IOException) {
                if (socket.isClosed) throw e
            }
        }
        return null
    }

    override fun close() = sockets.forEach(ServerSocket::close)

    private fun handle(client: Socket): String? {
        client.soTimeout = 3_000
        val requestLine = client.getInputStream().readLine() ?: return null
        val parts = requestLine.split(' ')
        val url = parts.getOrNull(1)
            ?.takeIf { parts[0] == "GET" && it.startsWith("/") }
            ?.let { runCatching { "http://localhost$it".toHttpUrl() }.getOrNull() }
        val key = url?.takeIf { it.encodedPath == "/callback" && stateMatches(it.queryParameter("state")) }
            ?.queryParameter("api_key")
            ?.takeIf { it.isNotBlank() && it.length <= 512 }
        val answer = when {
            key != null -> "HTTP/1.1 303 See Other\r\nLocation: /done\r\nContent-Length: 0\r\n$COMMON_HEADERS\r\n"
            url?.encodedPath == "/done" -> {
                donePageServed = true
                val body = "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width\">" +
                    "<title>Raidboard</title><p style=\"font:18px sans-serif;margin:2em\">$pageText</p>"
                "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n" +
                    "Content-Length: ${body.toByteArray().size}\r\n$COMMON_HEADERS\r\n$body"
            }
            else -> "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n$COMMON_HEADERS\r\n"
        }
        // Der Schlüssel zählt auch, wenn der Browser die Verbindung schon geschlossen hat.
        try {
            client.getOutputStream().apply { write(answer.toByteArray()); flush() }
        } catch (_: IOException) {
        }
        return key
    }

    private fun java.io.InputStream.readLine(): String? {
        val line = StringBuilder()
        while (line.length < MAX_LINE) {
            when (val byte = read()) {
                -1 -> return null
                '\n'.code -> return line.toString().trimEnd('\r')
                else -> line.append(byte.toChar())
            }
        }
        return null
    }

    private fun stateMatches(received: String?): Boolean =
        received != null && MessageDigest.isEqual(received.toByteArray(), state.toByteArray())

    companion object {
        /**
         * Belegt denselben Port auf 127.0.0.1 und ::1. Sonst könnte eine andere App den freien Teil von
         * `localhost` übernehmen und den Schlüssel abfangen.
         */
        private fun openSockets(): List<ServerSocket> {
            fun open(address: String, port: Int) =
                ServerSocket(port, 8, InetAddress.getByName(address)).apply { soTimeout = POLL_MILLIS }

            val hasIpv6 = try {
                open("::1", 0).close()
                true
            } catch (_: IOException) {
                false
            }
            repeat(20) {
                val v4 = open("127.0.0.1", 0)
                if (!hasIpv6) return listOf(v4)
                try {
                    return listOf(v4, open("::1", v4.localPort))
                } catch (_: IOException) {
                    v4.close()
                }
            }
            throw IOException("no free port on localhost")
        }

        private const val POLL_MILLIS = 200
        private const val DONE_PAGE_NANOS = 2_000_000_000L
        private const val COMMON_HEADERS =
            "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n"
        private const val MAX_LINE = 8 * 1024
        internal val READ_SCOPES = listOf("role:viewer")
        internal val CONTROL_SCOPES = listOf("array:update", "docker:update", "vms:update", "notifications:update")
    }
}
