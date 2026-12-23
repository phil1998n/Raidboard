// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.widget

import android.app.Activity
import android.app.job.JobParameters
import android.app.job.JobService
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.github.phil1998n.raidboard.MainActivity
import io.github.phil1998n.raidboard.RaidboardApplication
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

private val Context.raidboard get() = applicationContext as RaidboardApplication

/** Nimmt Ereignisse des Startbildschirms an. Netzwerk läuft nur im [WidgetJob], hier bleiben dafür zu wenige Sekunden. */
class ServerWidget : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_REFRESH -> work(context) { it.refreshFromTap(intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, 0)) }
            Intent.ACTION_LOCALE_CHANGED -> work(context) { it.draw() }
            else -> super.onReceive(context, intent)
        }
    }

    // Kommt auch nach jedem Neustart und jedem Update der App.
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = work(context) {
        it.synchronize()
        it.schedule()
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) = work(context) { it.draw() }

    override fun onDeleted(context: Context, ids: IntArray) = work(context) {
        it.synchronize()
        it.schedule()
    }

    private fun work(context: Context, block: suspend (Widgets) -> Unit) {
        val app = context.raidboard
        val pending: BroadcastReceiver.PendingResult? = goAsync()
        app.container.scope.launch {
            try {
                block(app.widgets)
            } finally {
                pending?.finish()
            }
        }
    }

    companion object {
        const val ACTION_REFRESH = "io.github.phil1998n.raidboard.REFRESH_WIDGET"
    }
}

class WidgetJob : JobService() {
    private val running = mutableMapOf<Int, Job>()

    override fun onStartJob(params: JobParameters): Boolean {
        running[params.jobId] = raidboard.container.scope.launch {
            try {
                raidboard.widgets.refresh(params.extras.getString(Widgets.ASKED))
            } finally {
                jobFinished(params, false)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        running.remove(params.jobId)?.cancel()
        // Ein verlangter Abruf läuft später noch einmal an, der regelmäßige kommt von selbst wieder.
        return params.jobId == Widgets.REFRESH_JOB
    }
}

/**
 * Zwischenstation beim Tipp auf ein Widget. MainActivity nimmt von außen bewusst keine Angaben an, deshalb wählt diese
 * nicht exportierte Activity den Server und öffnet dann die App, mit der App-Sperre davor.
 */
class WidgetOpenActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        val app = raidboard
        app.container.scope.launch {
            app.widgets.serverOf(id)?.let { app.container.store.activate(it.id) }
        }
        startActivity(
            Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        finish()
    }
}
