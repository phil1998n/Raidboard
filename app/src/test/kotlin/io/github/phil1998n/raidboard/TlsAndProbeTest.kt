// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.api.GraphQlUnraidApi
import io.github.phil1998n.raidboard.data.net.ServerHttpClient
import io.github.phil1998n.raidboard.data.net.ServerProbe
import io.github.phil1998n.raidboard.data.net.ServerUrl
import io.github.phil1998n.raidboard.data.net.sha256
import io.github.phil1998n.raidboard.data.net.toFailure
import io.github.phil1998n.raidboard.domain.*
import java.io.IOException
import java.net.InetAddress
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import mockwebserver3.MockResponse
import okhttp3.Request
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TlsAndProbeTest {
    private fun secured(name: String, block: (FakeUnraid, HeldCertificate) -> Unit) = FakeUnraid().use { unraid ->
        val certificate = HeldCertificate.Builder().commonName(name).addSubjectAlternativeName(name).build()
        unraid.server.useHttps(HandshakeCertificates.Builder().heldCertificate(certificate).build().sslSocketFactory())
        unraid.server.start()
        block(unraid, certificate)
    }

    private fun api(address: ServerAddress) = GraphQlUnraidApi(Server("s", "T", address, apiKey = "secret-key"))

    @Test fun asksBeforeTrustingASelfSignedCertificate() = secured("localhost") { unraid, certificate ->
        val failure = assertFails<ApiFailure.CertificateUntrusted> { ServerProbe().check(ServerAddress(unraid.url)) }
        assertEquals(certificate.certificate.sha256(), failure.certificate.sha256)
        assertEquals(unraid.url, failure.address)
        assertTrue("vor der Bestätigung darf nichts gesendet werden", unraid.keysSeen.isEmpty())
        val trusted = ServerAddress(unraid.url, failure.certificate.sha256)
        runBlocking {
            ServerProbe().check(trusted)
            assertEquals("Tower", api(trusted).system().hostname)
        }
    }

    @Test fun acceptsAConfirmedCertificateForAnotherName() = secured("tower.local") { unraid, certificate ->
        runBlocking {
            assertEquals("Tower", api(ServerAddress(unraid.url, certificate.certificate.sha256())).system().hostname)
        }
    }

    @Test fun worksWithAServerWithoutHttp2() = FakeUnraid().use { unraid ->
        unraid.server.start()
        val certificate = HeldCertificate.Builder().commonName("tower.local").build()
        TlsFront(unraid.server.port, certificate).use { front ->
            assertFails<ApiFailure.CertificateUntrusted> { ServerProbe().check(ServerAddress(front.url)) }
            assertTrue(unraid.keysSeen.isEmpty())
            runBlocking {
                val api = api(ServerAddress(front.url, certificate.certificate.sha256()))
                assertEquals("Tower", api.system().hostname)
                assertEquals(7.5, withTimeout(15_000) { api.containerStats().first() }.second.cpuPercent, 0.0)
                api.close()
            }
        }
    }

    @Test fun warnsWhenTheCertificateChanges() = secured("localhost") { unraid, _ ->
        assertFails<ApiFailure.CertificateChanged> { api(ServerAddress(unraid.url, "00:11")).system() }
        assertTrue(unraid.keysSeen.isEmpty())
    }

    /** Ein Name mit zwei Adressen, von denen die erste nicht antwortet, wie bei IPv6 und IPv4. */
    @Test fun asksForTheCertificateEvenIfAnotherRouteFails() = secured("localhost") { unraid, certificate ->
        val http = ServerHttpClient(ServerAddress(unraid.url))
        val twoRoutes = http.queries.newBuilder()
            .dns { listOf(InetAddress.getByName("127.0.0.2"), InetAddress.getByName("127.0.0.1")) }.build()
        val error = assertThrows(IOException::class.java) {
            twoRoutes.newCall(Request.Builder().url(unraid.url).build()).execute()
        }
        val failure = http.toFailure(error, isAction = false)
        assertEquals(certificate.certificate.sha256(), (failure as ApiFailure.CertificateUntrusted).certificate.sha256)
    }

    @Test fun probeWorksWithoutAKey() = FakeUnraid().use { unraid ->
        unraid.server.start()
        runBlocking { ServerProbe().check(ServerAddress(unraid.url)) }
        assertEquals(listOf(null), unraid.keysSeen.toList())
    }

    @Test fun probeReportsRedirectsAndLoginPages(): Unit = FakeUnraid().use { unraid ->
        unraid.server.start()
        unraid.answers["Probe"] = { MockResponse.Builder().code(302).addHeader("Location", "https://abc.myunraid.net/graphql").build() }
        assertEquals(
            "https://abc.myunraid.net",
            assertFails<ApiFailure.Redirected> { ServerProbe().check(ServerAddress(unraid.url)) }.target,
        )
        unraid.answers["Probe"] = { MockResponse.Builder().code(302).addHeader("Location", "/login").build() }
        assertFails<ApiFailure.NotUnraid> { ServerProbe().check(ServerAddress(unraid.url)) }
        unraid.answers["Probe"] = { MockResponse.Builder().body("<html>hi</html>").build() }
        assertFails<ApiFailure.NotUnraid> { ServerProbe().check(ServerAddress(unraid.url)) }
    }

    @Test fun understandsTypedAddresses() {
        assertEquals(listOf("https://tower.local", "http://tower.local"), ServerUrl.candidates(" tower.local "))
        assertEquals(listOf("http://192.168.1.10:8080"), ServerUrl.candidates("http://192.168.1.10:8080/Dashboard"))
        assertEquals(listOf("https://[fd00::1]"), ServerUrl.candidates("https://[fd00::1]/"))
        assertEquals(emptyList<String>(), ServerUrl.candidates("ftp://tower"))
        assertEquals(emptyList<String>(), ServerUrl.candidates("my tower"))
    }
}
