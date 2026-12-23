// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.components

import android.content.Context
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
    is ApiFailure.AppError -> context.getString(R.string.fail_app, detail.take(200))
    is ApiFailure.ServerError -> context.getString(R.string.fail_server, detail.take(200))
}
