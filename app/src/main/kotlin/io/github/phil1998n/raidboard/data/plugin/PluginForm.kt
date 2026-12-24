// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.plugin

import io.github.phil1998n.raidboard.domain.PluginCommand
import java.time.format.DateTimeFormatter
import java.util.Locale

private val TIME = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT)

/** Die Felder, die das Plugin für eine Änderung erwartet. */
internal fun PluginCommand.toForm(): Map<String, String> = when (this) {
    PluginCommand.Key -> mapOf("action" to "key")
    is PluginCommand.Register -> mapOf(
        "action" to "register", "client" to client, "name" to name, "level" to level.key,
        "endpoint" to subscription.endpoint, "p256dh" to subscription.publicKey, "auth" to subscription.auth,
    )
    is PluginCommand.Test -> mapOf("action" to "test", "client" to client)
    is PluginCommand.Unregister -> mapOf("action" to "remove", "client" to client)
    is PluginCommand.Switch -> mapOf("action" to "setting", "name" to feature.key, "value" to on.toField())
    is PluginCommand.SavePlan -> mapOf(
        "action" to "plan_save", "id" to plan.id, "job" to plan.action.key, "target" to plan.target, "time" to plan.time.format(TIME),
        "enabled" to plan.enabled.toField(),
        plan.date.let { date -> if (date != null) "date" to date.toString() else "days" to plan.days.map { it.value }.sorted().joinToString(",") },
    )
    is PluginCommand.SkipPlan -> mapOf("action" to "plan_skip", "id" to id, "value" to skip.toField()) +
        listOfNotNull(next?.let { "next" to it.epochSecond.toString() })
    is PluginCommand.EnablePlan -> mapOf("action" to "plan_enable", "id" to id, "value" to enabled.toField())
    is PluginCommand.RemovePlan -> mapOf("action" to "plan_remove", "id" to id)
}

private fun Boolean.toField() = if (this) "1" else "0"
