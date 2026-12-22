package io.github.phil1998n.raidboard.domain

/** SSH-Zugang eines Servers. */
data class SshSettings(
    val port: Int = 22,
    /** Bestätigter Hostschlüssel als "Art Base64". */
    val hostKey: String? = null,
    /** Der Schlüssel dieses Handys ist auf dem Server eingetragen, ein Passwort ist nicht mehr nötig. */
    val keyInstalled: Boolean = false,
)

sealed class SshFailure(message: String? = null) : Exception(message) {
    class Unreachable : SshFailure()
    /** Das Gerät antwortet, aber nicht auf diesem Port. Meist ist SSH in Unraid ausgeschaltet. */
    class Refused : SshFailure()
    class HostKeyUnknown(val hostKey: String, val fingerprint: String) : SshFailure()
    class HostKeyChanged(val hostKey: String, val fingerprint: String) : SshFailure()
    class Rejected : SshFailure()
    class Incompatible : SshFailure()
    class Other(val detail: String) : SshFailure(detail)
}
