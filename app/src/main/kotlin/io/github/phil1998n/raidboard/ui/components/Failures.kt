// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import android.content.Context
import androidx.annotation.StringRes
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.ApiFailure

/** Verständlicher Text zu jedem Fehler. */
fun ApiFailure.text(context: Context): String = when (this) {
    is ApiFailure.Unreachable -> context.getString(R.string.fail_unreachable)
    is ApiFailure.Timeout -> context.getString(R.string.fail_timeout)
    is ApiFailure.KeyRejected -> context.getString(R.string.fail_key_rejected)
    is ApiFailure.KeyUnreadable -> context.getString(R.string.fail_key_unreadable)
    is ApiFailure.MissingPermission -> context.getString(R.string.fail_permission)
    is ApiFailure.CertificateUntrusted -> context.getString(R.string.fail_cert_untrusted)
    is ApiFailure.CertificateChanged -> context.getString(R.string.fail_cert_changed)
    is ApiFailure.TlsFailed -> context.getString(R.string.fail_tls)
    is ApiFailure.Redirected -> context.getString(R.string.fail_redirected, target)
    is ApiFailure.UnencryptedPublicAddress -> context.getString(R.string.fail_public_http)
    is ApiFailure.NotUnraid -> context.getString(R.string.fail_not_unraid)
    is ApiFailure.Unsupported -> context.getString(R.string.fail_unsupported)
    is ApiFailure.RateLimited -> context.getString(R.string.fail_rate_limited)
    is ApiFailure.NoStats -> context.getString(if (signInHelps) R.string.fail_no_stats_sign_in else R.string.fail_no_stats)
    is ApiFailure.StillSearching -> context.getString(R.string.fail_still_searching)
    is ApiFailure.OutcomeUnknown -> context.getString(R.string.fail_outcome_unknown)
    is ApiFailure.SignInRequired -> context.getString(R.string.fail_sign_in_required)
    is ApiFailure.PasswordRejected -> context.getString(R.string.fail_password_rejected)
    is ApiFailure.SignInBlocked -> context.getString(R.string.fail_sign_in_blocked)
    is ApiFailure.PasswordUnencrypted -> context.getString(R.string.fail_password_unencrypted)
    is ApiFailure.ChangedMeanwhile -> context.getString(R.string.fail_changed_meanwhile)
    is ApiFailure.ArrayStillStopped -> context.getString(R.string.fail_array_still_stopped)
    is ApiFailure.NotApplied -> context.getString(R.string.fail_not_applied)
    is ApiFailure.DiskStillAwake -> context.getString(R.string.fail_disk_awake)
    is ApiFailure.MoverUnavailable -> context.getString(R.string.fail_mover)
    is ApiFailure.PluginRefused -> context.getString(pluginReason(reason) ?: R.string.plugin_refused, reason.take(40))
    is ApiFailure.PushUnavailable -> context.getString(
        when (this.reason) {
            ApiFailure.PushUnavailable.Reason.NO_GOOGLE -> R.string.push_no_google
            ApiFailure.PushUnavailable.Reason.REFUSED -> R.string.push_refused
            ApiFailure.PushUnavailable.Reason.NO_ANSWER -> R.string.push_no_answer
        },
    )
    is ApiFailure.AppError -> context.getString(R.string.fail_app, detail.take(200))
    is ApiFailure.ServerError -> context.getString(R.string.fail_server, detail.take(200))
}

/** Text zu einem Kürzel des Raidboard-Plugins. `null` bei einem, das diese App nicht kennt. */
@StringRes
fun pluginReason(reason: String): Int? = when (reason) {
    "missing" -> R.string.plugin_reason_missing
    "too_many" -> R.string.plugin_reason_too_many
    "too_many_plans" -> R.string.plugin_reason_too_many_plans
    "past" -> R.string.plugin_reason_past
    "no_container" -> R.string.plugin_reason_no_container
    "unknown_plan" -> R.string.plugin_reason_unknown_plan
    "no_zone" -> R.string.plugin_reason_no_zone
    "busy" -> R.string.plugin_reason_busy
    "boot_missing" -> R.string.plugin_reason_boot_missing
    "boot_readonly" -> R.string.plugin_reason_boot_readonly
    "storage" -> R.string.plugin_reason_storage
    "damaged" -> R.string.plugin_reason_damaged
    "agents_off" -> R.string.plugin_reason_agents_off
    "never_checked" -> R.string.plugin_reason_never_checked
    "not_announced" -> R.string.plugin_reason_not_announced
    "array_busy" -> R.string.plugin_reason_array_busy
    "array_unknown" -> R.string.plugin_reason_array_unknown
    "mover" -> R.string.plugin_reason_mover
    "not_running" -> R.string.plugin_reason_not_running
    "cancelled" -> R.string.plugin_reason_cancelled
    "docker" -> R.string.plugin_reason_docker
    "refused" -> R.string.plugin_reason_refused
    "no_smart" -> R.string.plugin_reason_no_smart
    "no_fans" -> R.string.plugin_reason_no_fans
    "no_gpu" -> R.string.plugin_reason_no_gpu
    "no_zfs" -> R.string.plugin_reason_no_zfs
    "no_mdns" -> R.string.plugin_reason_no_mdns
    "demo" -> R.string.plugin_reason_demo
    else -> null
}
