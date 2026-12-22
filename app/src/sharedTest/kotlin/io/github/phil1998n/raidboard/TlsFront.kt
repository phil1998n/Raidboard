// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.Socket
import javax.net.ssl.SSLContext
import kotlin.concurrent.thread
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate

/**
 * Nimmt TLS an und reicht den Inhalt an den unverschlüsselten [FakeUnraid] weiter, wie ein vorgeschalteter Webserver
 * ohne HTTP/2. MockWebServer selbst stürzt mit TLS auf Android 8 ab, weil das System dort keine Servernamen liefert.
 */
class TlsFront(private val targetPort: Int, certificate: HeldCertificate) : AutoCloseable {
    private val listener = HandshakeCertificates.Builder().heldCertificate(certificate).build().let { certificates ->
        SSLContext.getInstance("TLS").apply { init(arrayOf(certificates.keyManager), null, null) }
            .serverSocketFactory.createServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    }
    val url = "https://localhost:${listener.localPort}"

    init {
        thread(isDaemon = true) {
            try {
                while (true) listener.accept().let { client -> thread(isDaemon = true) { serve(client) } }
            } catch (_: IOException) {
                // close() beendet die Schleife.
            }
        }
    }

    private fun serve(client: Socket) {
        try {
            // Lehnt die App das Zertifikat ab, scheitert schon das hier, und der Server dahinter sieht nichts.
            val request = client.getInputStream().also { (client as javax.net.ssl.SSLSocket).startHandshake() }
            Socket("127.0.0.1", targetPort).use { server ->
                val answers = thread(isDaemon = true) { server.getInputStream().pipeTo(client.getOutputStream()); client.close() }
                request.pipeTo(server.getOutputStream())
                server.shutdownOutput()
                answers.join()
            }
        } catch (_: IOException) {
            // Abgebrochene Verbindungen gehören zum Test.
        } finally {
            runCatching { client.close() }
        }
    }

    private fun InputStream.pipeTo(output: OutputStream) = try {
        val buffer = ByteArray(8192)
        while (true) {
            val count = read(buffer)
            if (count < 0) break
            output.write(buffer, 0, count)
            output.flush()
        }
    } catch (_: IOException) {
        // Eine Seite hat aufgelegt.
    }

    override fun close() = listener.close()
}
