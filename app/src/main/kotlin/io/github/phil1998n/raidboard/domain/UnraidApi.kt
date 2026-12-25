// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

import kotlinx.coroutines.flow.Flow

/** Zugriff auf einen Server. Alle Funktionen werfen bei Fehlern [ApiFailure]. */
interface UnraidApi {
    suspend fun identity(): ServerIdentity
    suspend fun permissions(): Permissions
    suspend fun system(): SystemStatus

    /** `null`, wenn die API-Version das nicht kann, ohne Platten aufzuwecken. */
    suspend fun temperatures(): List<TemperatureReading>?
    suspend fun storage(): StorageStatus
    /** Neueste Prüfung zuerst. */
    suspend fun parityHistory(): List<ParityRun>

    /** Nur Anschlüsse des Servers selbst, nicht die von Containern und VMs. */
    suspend fun network(): List<NetworkInterface>

    /** `null`, wenn keine USV eingerichtet ist oder der Schlüssel sie nicht lesen darf. */
    suspend fun ups(): UpsStatus?
    /** Dateinamen der installierten Unraid-Plugins, etwa `nut-dw.plg`. Leer, wenn der Server das nicht verrät. */
    suspend fun plugins(): List<String>

    /**
     * Letzte Zeile einer Datei aus `/var/log`. Darüber stellt das Raidboard-Plugin seinen Stand bereit.
     * `null`, wenn es die Datei nicht gibt oder der Schlüssel sie nicht lesen darf.
     */
    suspend fun lastLogLine(file: String): String?
    suspend fun shares(): List<Share>
    suspend fun containers(): List<Container>
    suspend fun containerLogs(id: String, lines: Int): List<LogLine>

    /** Platzbedarf nach Kennung des Containers. Kann auf langsamen Servern Minuten dauern. */
    suspend fun containerSizes(): Map<String, ContainerSize>

    /** Fortlaufende Auslastung, je Element ein Container. */
    fun containerStats(): Flow<Pair<String, ContainerStats>>
    suspend fun virtualMachines(): List<VirtualMachine>
    suspend fun unreadCounts(): NotificationCounts
    suspend fun notifications(archived: Boolean): List<ServerNotification>
    /** Ungelesene Warnungen und Alarme. */
    suspend fun alerts(): List<ServerNotification>
    suspend fun run(action: ServerAction)
}
