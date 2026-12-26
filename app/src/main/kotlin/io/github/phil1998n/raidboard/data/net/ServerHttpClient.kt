// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.net

import android.annotation.SuppressLint
import io.github.phil1998n.raidboard.domain.CertificateInfo
import io.github.phil1998n.raidboard.domain.ServerAddress
import java.net.Proxy
import java.net.Socket
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import javax.net.SocketFactory
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import okhttp3.ConnectionPool
import okhttp3.Dns
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.internal.tls.OkHostnameVerifier

fun X509Certificate.sha256(): String =
    MessageDigest.getInstance("SHA-256").digest(encoded).joinToString(":") { "%02X".format(it) }

fun X509Certificate.toInfo() = CertificateInfo(
    sha256 = sha256(),
    subject = subjectX500Principal.name,
    issuer = issuerX500Principal.name,
    validUntilEpochMillis = notAfter.time,
)

/** Das Zertifikat ist weder dem System bekannt noch von der Person bestätigt. */
class UntrustedCertificateException(val certificate: CertificateInfo, val replacesPinned: Boolean) :
    CertificateException("certificate not trusted")

/**
 * Vertraut dem System und zusätzlich genau dem einen bestätigten Zertifikat.
 * Unbekannte Zertifikate werden nie stillschweigend akzeptiert.
 */
@SuppressLint("CustomX509TrustManager")
internal class PinningTrustManager(
    private val system: X509TrustManager,
    private val pinned: String?,
) : X509TrustManager {
    override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
        val leaf = chain.firstOrNull() ?: throw CertificateException("empty chain")
        if (pinned != null && leaf.sha256() == pinned) return
        try {
            system.checkServerTrusted(chain, authType)
        } catch (_: CertificateException) {
            throw UntrustedCertificateException(leaf.toInfo(), replacesPinned = pinned != null)
        }
    }

    override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) =
        system.checkClientTrusted(chain, authType)

    override fun getAcceptedIssuers(): Array<X509Certificate> = system.acceptedIssuers
}

/**
 * HTTP-Zugang zu genau einer Serveradresse. Ohne TLS gilt er nur in dem Netz, für das er entstand: Danach baut er keine
 * Verbindung mehr auf, weil unter derselben Adresse ein anderes Gerät stehen kann.
 */
class ServerHttpClient(val address: ServerAddress, private val networkGeneration: () -> Int = { 0 }, val network: Int = networkGeneration()) {
    private val plainSockets = PlainSocketFactory { networkGeneration() == network }
    private val hostnameMismatch = AtomicReference<X509Certificate?>()

    private val verifier = HostnameVerifier { hostname, session ->
        val leaf = session.peerCertificates.firstOrNull() as? X509Certificate
        when {
            leaf == null -> false
            leaf.sha256() == address.pinnedCertificate -> true
            OkHostnameVerifier.verify(hostname, session) -> true
            else -> {
                hostnameMismatch.set(leaf)
                false
            }
        }
    }

    /** Für Abfragen, die gefahrlos wiederholt werden dürfen. */
    val queries: OkHttpClient = run {
        val trustManager = PinningTrustManager(systemTrustManager(), address.pinnedCertificate)
        val sslContext = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trustManager), null) }
        OkHttpClient.Builder()
            // Umleitungen meldet die App, statt den Schlüssel an ein anderes Ziel mitzuschicken.
            .followRedirects(false)
            .followSslRedirects(false)
            .sslSocketFactory(sslContext.socketFactory, trustManager)
            .hostnameVerifier(verifier)
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(20, TimeUnit.SECONDS)
            .writeTimeout(20, TimeUnit.SECONDS)
            .apply {
                if (!address.isEncrypted) {
                    dns(PrivateOnlyDns())
                    // Ein Proxy im WLAN bekäme den Schlüssel sonst im Klartext.
                    proxy(Proxy.NO_PROXY)
                    // OkHttp löst IP-Adressen ohne DNS auf, deshalb prüft auch der Verbindungsaufbau das Ziel.
                    socketFactory(plainSockets)
                }
            }
            .build()
    }

    /** Für Aktionen: nie automatisch wiederholen, dafür lange auf das Ergebnis warten. */
    val actions: OkHttpClient = queries.newBuilder()
        .retryOnConnectionFailure(false)
        .connectionPool(ConnectionPool(0, 1, TimeUnit.SECONDS))
        .readTimeout(10, TimeUnit.MINUTES)
        .build()

    /**
     * Eine nackte Verbindung zu genau diesem Server, für die eingebettete Weboberfläche. Ohne TLS gelten dieselben
     * Prüfungen wie sonst, mit TLS prüft die Webansicht das Zertifikat.
     */
    fun connect(): Socket {
        val url = address.url.toHttpUrl()
        val (sockets, dns) = if (address.isEncrypted) SocketFactory.getDefault() to Dns.SYSTEM else plainSockets to PrivateOnlyDns()
        return sockets.connectToFirst(dns.lookup(url.host), url.port, 5_000)
    }

    /** Zertifikat, dessen Name nicht zur Adresse passte, seit dem letzten Aufruf. */
    fun takeHostnameMismatch(): CertificateInfo? = hostnameMismatch.getAndSet(null)?.toInfo()

    private fun systemTrustManager(): X509TrustManager {
        val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        factory.init(null as KeyStore?)
        return factory.trustManagers.filterIsInstance<X509TrustManager>().first()
    }
}
