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
    private val socket = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1")).apply { soTimeout = POLL_MILLIS }

    fun authorizationUrl(baseUrl: String, allowControl: Boolean): String = baseUrl.toHttpUrl().newBuilder()
        .addPathSegment("ApiKeyAuthorize")
        .addQueryParameter("name", "Raidboard")
        .addQueryParameter("description", "Raidboard for Android")
        .addQueryParameter("scopes", (READ_SCOPES + if (allowControl) CONTROL_SCOPES else emptyList()).joinToString(","))
        .addQueryParameter("redirect_uri", "http://localhost:${socket.localPort}/callback")
        .addQueryParameter("state", state)
        .build()
        .toString()

    /** Wartet auf den Schlüssel. Endet durch Abbruch der Coroutine oder [close]. */
    suspend fun awaitKey(): String = withContext(Dispatchers.IO) {
        while (true) {
            ensureActive()
            val key = try {
                socket.accept().use(::handle)
            } catch (_: SocketTimeoutException) {
                null
            } catch (e: IOException) {
                if (socket.isClosed) throw e
                null
            }
            if (key != null) return@withContext key
        }
        @Suppress("UNREACHABLE_CODE") error("unreachable")
    }

    override fun close() = socket.close()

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
        val body = "<!doctype html><meta charset=utf-8><meta name=viewport content=\"width=device-width\">" +
            "<title>Raidboard</title><p style=\"font:18px sans-serif;margin:2em\">$pageText</p>"
        val answer = if (key != null) {
            "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: ${body.toByteArray().size}\r\n" +
                "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n$body"
        } else {
            "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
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
        private const val POLL_MILLIS = 500
        private const val MAX_LINE = 8 * 1024
        internal val READ_SCOPES = listOf("role:viewer")
        internal val CONTROL_SCOPES = listOf("array:update", "docker:update", "vms:update", "notifications:update")
    }
}
