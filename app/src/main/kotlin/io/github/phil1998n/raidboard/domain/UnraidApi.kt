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
    suspend fun shares(): List<Share>
    suspend fun containers(): List<Container>
    suspend fun containerLogs(id: String, lines: Int): List<LogLine>

    /** Fortlaufende Auslastung, je Element ein Container. */
    fun containerStats(): Flow<Pair<String, ContainerStats>>
    suspend fun virtualMachines(): List<VirtualMachine>
    suspend fun unreadCounts(): NotificationCounts
    suspend fun notifications(archived: Boolean): List<ServerNotification>
    suspend fun run(action: ServerAction)
}
