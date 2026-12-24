// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

data class CertificateInfo(
    val sha256: String,
    val subject: String,
    val issuer: String,
    val validUntilEpochMillis: Long,
)

/** Alle Fehler, die die Oberfläche unterscheiden kann. */
sealed class ApiFailure(message: String? = null, cause: Throwable? = null) : Exception(message, cause) {
    /** Keine Verbindung zustande gekommen, es wurde sicher nichts ausgeführt. */
    class Unreachable(cause: Throwable? = null) : ApiFailure(cause = cause)
    class Timeout(cause: Throwable? = null) : ApiFailure(cause = cause)
    class KeyRejected : ApiFailure()
    class KeyUnreadable : ApiFailure()
    class MissingPermission : ApiFailure()
    class CertificateUntrusted(val address: String, val certificate: CertificateInfo) : ApiFailure()
    class CertificateChanged(val address: String, val certificate: CertificateInfo) : ApiFailure()
    class TlsFailed(cause: Throwable? = null) : ApiFailure(cause = cause)
    class Redirected(val target: String) : ApiFailure()
    /** HTTP ist nur zu Adressen im eigenen Netz erlaubt, sonst reist der Schlüssel offen durchs Internet. */
    class UnencryptedPublicAddress : ApiFailure()
    class NotUnraid : ApiFailure()
    class Unsupported(detail: String? = null) : ApiFailure(detail)
    class RateLimited : ApiFailure()

    /**
     * Die Verbindung steht, aber es kommen keine Werte. Stirbt `docker stats` auf dem Server, startet die API es nicht neu.
     * [signInHelps]: Mit einer Anmeldung als root kämen sie aus der Weboberfläche.
     */
    class NoStats(val signInHelps: Boolean = false) : ApiFailure()

    /** Die Verbindung riss während einer Aktion ab. Sie kann trotzdem ausgeführt worden sein. */
    class OutcomeUnknown(cause: Throwable? = null) : ApiFailure(cause = cause)
    /** Die Antwort auf die Suche nach Updates blieb aus, der Server sucht wahrscheinlich noch. */
    class StillSearching : ApiFailure()
    /** Die Aktion geht nur mit Anmeldung an der Weboberfläche, und es gibt keine gültige Sitzung. */
    class SignInRequired : ApiFailure()
    class PasswordRejected : ApiFailure()
    /** Unraid nimmt nach drei falschen Passwörtern 15 Minuten lang keines mehr an. */
    class SignInBlocked : ApiFailure()
    /** Das Passwort ginge unverschlüsselt durchs Netz, und dazu fehlt das Ja. */
    class PasswordUnencrypted : ApiFailure()
    /** Jemand hat die Einstellung seit dem Lesen geändert. Es wurde nichts überschrieben. */
    class ChangedMeanwhile : ApiFailure()
    /** Der Startbefehl kam an, das Array steht aber noch. Bei verschlüsselten Platten meist ein falsches Passwort. */
    class ArrayStillStopped : ApiFailure()
    /** Der Server hat geantwortet, die Einstellung steht danach aber nicht so da wie gewünscht. */
    class NotApplied : ApiFailure()
    /** Der Befehl kam an, die Platte läuft aber weiter. Meist greift gerade etwas auf sie zu. */
    class DiskStillAwake : ApiFailure()
    /** Der Mover lässt sich gerade nicht starten, etwa weil er schon läuft oder das Array steht. */
    class MoverUnavailable : ApiFailure()
    /** Das Raidboard-Plugin hat abgelehnt. [reason] ist sein Kürzel dafür. */
    class PluginRefused(val reason: String) : ApiFailure(reason)
    /** Dieses Handy bekommt keine Sofortmeldungen. */
    class PushUnavailable(val reason: Reason) : ApiFailure(reason.name) {
        enum class Reason { NO_GOOGLE, REFUSED, NO_ANSWER }
    }
    /** Ein Fehler in Raidboard selbst, der Server kann nichts dafür. */
    class AppError(val detail: String) : ApiFailure(detail)
    class ServerError(val detail: String) : ApiFailure(detail)
}
