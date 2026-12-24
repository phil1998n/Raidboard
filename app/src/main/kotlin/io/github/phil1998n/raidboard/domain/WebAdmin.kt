// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

import java.io.OutputStream
import java.net.Socket
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.StateFlow

/**
 * Verwaltung über die Weboberfläche von Unraid. Die API kann Freigaben nur lesen und den Server weder neu starten
 * noch herunterfahren. Dafür braucht es die Anmeldung als root. Alle Funktionen werfen bei Fehlern [ApiFailure].
 */
interface WebAdmin {
    /** Ob ohne neue Eingabe des Passworts gearbeitet werden kann. */
    val signedIn: StateFlow<Boolean>

    /** Die Adresse samt Netz, an die das Passwort ginge. Die Oberfläche warnt damit vor unverschlüsselten Verbindungen. */
    suspend fun address(): UnencryptedConsent

    /**
     * Meldet als root an. Nach drei falschen Passwörtern sperrt Unraid die Anmeldung für 15 Minuten.
     * [allowUnencrypted] ist die HTTP-Adresse, für die es ein ausdrückliches Ja gibt. Für eine andere oder nach einem
     * Netzwechsel gilt es nicht.
     * Gemerkt wird das Passwort nur bei HTTPS.
     */
    suspend fun signIn(password: String, remember: Boolean, allowUnencrypted: UnencryptedConsent? = null)

    /** Wirft [ApiFailure.SignInRequired], wenn erst das Passwort eingegeben werden muss. */
    suspend fun requireSignIn()

    /** Beendet die Sitzung und vergisst ein gemerktes Passwort. */
    suspend fun signOut()

    /** Neustart und Herunterfahren gehen genau einmal raus. Reißt die Verbindung ab, ist das Ergebnis unbekannt. */
    suspend fun reboot()
    suspend fun shutDown()

    /** Sucht nach Updates für Container, so wie der Knopf auf der Docker-Seite. */
    suspend fun checkForUpdates()

    /** Wirft [ApiFailure.MoverUnavailable], wenn Unraid den Knopf dafür gerade sperrt. */
    suspend fun startMover()

    /** `null`, wenn der Server das nicht verrät. */
    suspend fun moverRunning(): Boolean?

    /** [disk] ist Unraids Name wie `disk1`, `null` meint alle Laufwerke. */
    suspend fun spin(disk: String?, up: Boolean)

    /** Weckt schlafende Platten nicht auf. Dann ist der Bericht leer. */
    suspend fun smart(disk: String, device: String): SmartReport

    suspend fun share(name: String): ShareSettings

    /** [original] ist der gelesene Stand, `null` legt eine neue Freigabe an. */
    suspend fun saveShare(original: ShareSettings?, changed: ShareSettings)

    /** `null`, wenn SMB auf dem Server aus ist. */
    suspend fun shareExport(name: String): ShareExport?
    suspend fun saveShareExport(name: String, original: ShareExport, changed: ShareExport)

    /** Angemeldete Sitzung für die eingebettete Weboberfläche. */
    suspend fun browserSession(): BrowserSession

    /**
     * Auslastung der laufenden Container, wie sie die Docker-Seite zeigt. Ersatz für den Datenstrom der API.
     * Wirft [ApiFailure.NoStats], wenn keine Werte kommen.
     */
    fun containerStats(): Flow<Pair<String, ContainerStats>>

    /** Die USV am NUT-Plugin, das die API nicht kennt. `null`, wenn NUT nicht läuft. */
    suspend fun nutUps(): UpsStatus?

    /** Ändert etwas am Raidboard-Plugin. Lehnt es ab, wirft das [ApiFailure.PluginRefused]. */
    suspend fun plugin(command: PluginCommand): PluginAnswer

    /** Lädt eine Datei des Servers mit der angemeldeten Sitzung, etwa die Diagnose. */
    suspend fun download(url: String, target: OutputStream)
}

class BrowserSession(
    val address: ServerAddress,
    val cookie: String,
    /** Über http gilt die Sitzung nur in diesem Netz. */
    val network: Int = 0,
    /** Baut geprüfte Verbindungen zum Server auf. Nur bei http, dort darf die Webansicht nicht selbst verbinden. */
    val connect: ((port: Int) -> Socket)? = null,
) {
    // Das Cookie ist so viel wert wie das Passwort.
    override fun toString() = "BrowserSession(${address.url})"
}

enum class Allocation(val value: String) { HIGH_WATER("highwater"), FILL_UP("fillup"), MOST_FREE("mostfree") }

/** Einstellungen einer Freigabe, wie Unraid sie speichert. */
data class ShareSettings(
    val name: String,
    val comment: String = "",
    /** `null`: Neue Dateien landen direkt auf dem Array. */
    val primaryPool: String? = null,
    val secondary: Secondary = Secondary.None,
    /** Mover-Richtung: `true` verschiebt vom zweiten auf den ersten Speicher. */
    val moverToPrimary: Boolean = false,
    /** Mindestens frei zu haltender Platz in Kilobyte, so rechnet Unraid. */
    val floorKilobytes: Long = 0,
    val allocation: Allocation = Allocation.HIGH_WATER,
    /** Leer: beliebig aufteilen. "0": nie von selbst. Sonst die Zahl der Ebenen, die aufgeteilt werden. */
    val splitLevel: String = "",
    /** Leer: alle Platten. */
    val include: Set<String> = emptySet(),
    val exclude: Set<String> = emptySet(),
) {
    sealed interface Secondary {
        data object None : Secondary
        data object Array : Secondary
        data class Pool(val name: String) : Secondary
    }

    /** Nur dann verteilt Unraid Dateien auf Array-Platten. */
    val usesArray: Boolean get() = primaryPool == null || secondary == Secondary.Array
}

/** Freigabe im Windows-Netzwerk (SMB). */
data class ShareExport(
    val mode: String,
    val security: Security,
    val caseSensitive: String,
    val timeMachineLimit: String,
) {
    enum class Security(val value: String) { PUBLIC("public"), SECURE("secure"), PRIVATE("private") }

    val visible: Boolean get() = mode != OFF && "h" !in mode
    val enabled: Boolean get() = mode != OFF

    /** Behält eine Time-Machine-Einstellung bei, die Raidboard nicht anzeigt. */
    fun with(enabled: Boolean, hidden: Boolean) = copy(mode = if (!enabled) OFF else "e" + (if ("t" in mode) "t" else "") + (if (hidden) "h" else ""))

    companion object {
        const val OFF = "-"
    }
}
