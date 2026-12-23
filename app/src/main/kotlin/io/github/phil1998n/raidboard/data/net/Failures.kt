// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.net

import io.github.phil1998n.raidboard.domain.ApiFailure
import java.io.IOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLException
import javax.net.ssl.SSLPeerUnverifiedException

private fun Throwable.causes(): Sequence<Throwable> = generateSequence(this) { it.cause }.take(10)

/**
 * Hat ein Name mehrere Adressen (oft IPv4 und IPv6), meldet OkHttp den ersten Fehler und hängt die übrigen an.
 * Ein Zertifikatsfehler darf dabei nicht hinter "nicht erreichbar" verschwinden.
 */
private fun Throwable.allRoutes(): List<Throwable> = causes().flatMap { sequenceOf(it) + it.suppressed.asSequence().flatMap(Throwable::causes) }.toList()

/**
 * Übersetzt Netzwerkfehler. [isAction] entscheidet, ob ein Abbruch mitten in der Übertragung
 * als "Ergebnis unbekannt" gilt.
 */
internal fun ServerHttpClient.toFailure(error: IOException, isAction: Boolean): ApiFailure {
    val causes = error.causes().toList()
    val routes = error.allRoutes()
    routes.filterIsInstance<UntrustedCertificateException>().firstOrNull()?.let {
        return if (it.replacesPinned) ApiFailure.CertificateChanged(address.url, it.certificate)
        else ApiFailure.CertificateUntrusted(address.url, it.certificate)
    }
    if (routes.any { it is SSLPeerUnverifiedException }) {
        takeHostnameMismatch()?.let {
            return if (address.pinnedCertificate != null) ApiFailure.CertificateChanged(address.url, it)
            else ApiFailure.CertificateUntrusted(address.url, it)
        }
    }
    if (routes.any { it is PublicAddressException }) return ApiFailure.UnencryptedPublicAddress()
    val neverSent = causes.any {
        it is ConnectException || it is UnknownHostException || it is NoRouteToHostException ||
            (it is SocketTimeoutException && it.message.orEmpty().contains("connect", ignoreCase = true))
    }
    return when {
        neverSent -> ApiFailure.Unreachable(error)
        causes.any { it is SSLException } && !isAction -> ApiFailure.TlsFailed(error)
        isAction -> ApiFailure.OutcomeUnknown(error)
        causes.any { it is SocketTimeoutException } -> ApiFailure.Timeout(error)
        else -> ApiFailure.Unreachable(error)
    }
}

/** Übersetzt einen HTTP-Status. `null` heißt: Antwort weiter auswerten. */
internal fun failureForStatus(code: Int): ApiFailure? = when (code) {
    in 200..299, 400 -> null
    401 -> ApiFailure.KeyRejected()
    403 -> ApiFailure.MissingPermission()
    404, 405 -> ApiFailure.NotUnraid()
    429 -> ApiFailure.RateLimited()
    else -> ApiFailure.ServerError("HTTP $code")
}

/** Übersetzt eine GraphQL-Fehlermeldung der Unraid-API. */
internal fun failureForGraphQlError(message: String, code: String?): ApiFailure = when {
    code == "UNAUTHENTICATED" ||
        message.contains("csrf", ignoreCase = true) ||
        message.contains("api key", ignoreCase = true) ||
        message.contains("unauthorized", ignoreCase = true) -> ApiFailure.KeyRejected()

    code == "FORBIDDEN" || message.contains("forbidden", ignoreCase = true) -> ApiFailure.MissingPermission()

    code == "GRAPHQL_VALIDATION_FAILED" || message.startsWith("Cannot query field") ->
        ApiFailure.Unsupported(message)

    else -> ApiFailure.ServerError(message)
}
