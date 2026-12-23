// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.web

import io.github.phil1998n.raidboard.domain.UpsStatus
import io.github.phil1998n.raidboard.domain.UpsStatus.State
import kotlin.math.roundToInt

/**
 * Liest Zeilen wie `ups.status: OL CHRG`. Läuft NUT, erreicht aber die USV nicht, ist die Antwort leer.
 * Läuft es nicht, kommt etwas anderes als diese Zeilen.
 */
internal fun parseNut(body: String): UpsStatus? {
    if (body.isBlank()) return UpsStatus("", State.DISCONNECTED, "", null, null, null, null)
    val values = body.lineSequence().filter { ':' in it }.associate { it.substringBefore(':').trim() to it.substringAfter(':').trim() }
    val status = values["ups.status"] ?: return null
    fun number(key: String) = values[key]?.toDoubleOrNull()?.takeIf { it >= 0 }
    val flags = status.uppercase().split(' ').toSet()
    val load = number("ups.load")
    return UpsStatus(
        name = nutName(values["device.mfr"] ?: values["ups.mfr"], values["device.model"] ?: values["ups.model"]),
        state = when {
            // FSD: Der Server fährt gleich herunter.
            "LB" in flags || "FSD" in flags -> State.LOW_BATTERY
            "OB" in flags -> State.ON_BATTERY
            "RB" in flags -> State.REPLACE_BATTERY
            "OL" in flags -> State.ONLINE
            else -> State.UNKNOWN
        },
        rawState = status,
        chargePercent = number("battery.charge")?.roundToInt()?.takeIf { it <= 100 },
        runtimeSeconds = number("battery.runtime")?.roundToInt()?.takeIf { it > 0 },
        loadPercent = load?.roundToInt(),
        // Viele Geräte melden nur ihre Nennleistung, daraus rechnet auch das Plugin den Verbrauch.
        watts = (number("ups.realpower") ?: number("ups.realpower.nominal")?.let { nominal -> load?.let { nominal * it / 100 } })?.roundToInt(),
    )
}

private fun nutName(maker: String?, model: String?): String = when {
    model.isNullOrBlank() -> maker.orEmpty()
    maker.isNullOrBlank() || model.startsWith(maker, ignoreCase = true) -> model
    else -> "$maker $model"
}
