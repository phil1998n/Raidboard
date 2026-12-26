// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.work

import android.annotation.SuppressLint
import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import io.github.phil1998n.raidboard.AppContainer
import io.github.phil1998n.raidboard.MainActivity
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.RaidboardApplication
import io.github.phil1998n.raidboard.data.ActionResult
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.inAppLanguage
import io.github.phil1998n.raidboard.transfer.Transfer
import io.github.phil1998n.raidboard.transfer.TransferResult
import io.github.phil1998n.raidboard.transfer.grantFlags
import io.github.phil1998n.raidboard.transfer.grants
import io.github.phil1998n.raidboard.transfer.releaseTargetsExcept
import io.github.phil1998n.raidboard.ui.components.text
import io.github.phil1998n.raidboard.ui.screens.files.fileFailureText
import io.github.phil1998n.raidboard.ui.screens.files.shownName
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** Container-Updates, die gerade laufen, und was aus ihnen wurde. */
class ContainerUpdates {
    data class Running(val server: Server, val action: ServerAction)
    data class Finished(val server: Server, val action: ServerAction, val result: ActionResult)

    val running = MutableStateFlow<List<Running>>(emptyList())
    val finished = MutableSharedFlow<Finished>(extraBufferCapacity = 16)

    fun report(server: Server, action: ServerAction, result: ActionResult?) {
        if (!action.isUpdate) return
        val entry = Running(server, action)
        if (result == null) running.update { it + entry }
        else {
            running.update { it - entry }
            finished.tryEmit(Finished(server, action, result))
        }
    }

    private val ServerAction.isUpdate get() = this == ServerAction.UpdateAllContainers ||
        this is ServerAction.ContainerAction && kind == ServerAction.ContainerAction.Kind.UPDATE ||
        this is ServerAction.ContainerBatch && kind == ServerAction.ContainerAction.Kind.UPDATE
}

/** Der Name, wenn es um genau einen Container geht. */
internal val ServerAction.singleContainer: String? get() = when (this) {
    is ServerAction.ContainerAction -> name
    is ServerAction.ContainerBatch -> containers.singleOrNull()?.name
    else -> null
}

/**
 * Zeigt Übertragungen und Container-Updates in der Statusleiste und sorgt dafür, dass Android die App bis zu deren Ende
 * weiterlaufen lässt. Bei App-Sperre stehen in den Meldungen keine Namen.
 */
class OngoingWork(private val context: Context, private val container: AppContainer) {
    private val compat = NotificationManagerCompat.from(context)
    private val jobs = context.getSystemService(JobScheduler::class.java)
    private val transfers = container.transfers
    private val started = mutableSetOf<Long>()
    private var shown = emptySet<Int>()

    private val locked get() = container.store.data.value?.lockEnabled != false
    private val appVisible get() = ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)

    fun watch() {
        val main = Dispatchers.Main.immediate
        container.scope.launch(main) { transfers.active.collect(::keepTransfers) }
        container.scope.launch(main) {
            // Android verwirft Meldungen, die sich öfter ändern.
            transfers.current.collect { transfer ->
                if (transfer != null && transfers.active.value.any { it.id == transfer.id }) post(null, transferNotification(transfer), notificationId(transfer.id))
                delay(PROGRESS_MILLIS)
            }
        }
        container.scope.launch(main) { transfers.results.collect(::showResult) }
        container.scope.launch(main) { container.updates.running.collect(::keepUpdates) }
        container.scope.launch(main) { container.updates.finished.collect(::showUpdate) }
    }

    // Übertragungen

    /** Ab Android 14 gibt es dafür eigene Aufträge, davor einen Dienst mit Meldung. */
    private fun keepTransfers(active: List<Transfer>) {
        context.contentResolver.releaseTargetsExcept(active.flatMap { it.uris }.toSet())
        val new = active.filter { started.add(it.id) }
        started.retainAll(active.map { it.id }.toSet())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            new.forEach { runCatching { scheduleTransfer(it) } }
            TransferJob.finishAllExcept(active.map { it.id }.toSet(), jobs)
        } else {
            val service = Intent(context, TransferService::class.java)
            if (active.isEmpty()) TransferService.finish()
            // Scheitert der Start, läuft die Übertragung trotzdem, nur ohne die Zusage von Android.
            else new.forEach { transfer ->
                runCatching {
                    ContextCompat.startForegroundService(context, Intent(service).addFlags(transfer.grantFlags).apply { clipData = transfer.grants() })
                }
            }
        }
        shown.filter { it !in active.map { transfer -> notificationId(transfer.id) } }.forEach { compat.cancel(it) }
        shown = active.map { notificationId(it.id) }.toSet()
    }

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    @SuppressLint("MissingPermission")
    private fun scheduleTransfer(transfer: Transfer) {
        val total = transfer.totalBytes ?: JobInfo.NETWORK_BYTES_UNKNOWN.toLong()
        val job = JobInfo.Builder(transferJob(transfer.id), ComponentName(context, TransferJob::class.java)).setUserInitiated(true)
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setEstimatedNetworkBytes(if (transfer.upload) 0 else total, if (transfer.upload) total else 0)
        transfer.grants()?.let { job.setClipData(it, transfer.grantFlags) }
        jobs.schedule(job.build())
    }

    internal fun transferNotification(transfer: Transfer?): Notification {
        val texts = context.inAppLanguage()
        val builder = ongoing(texts)
        if (transfer == null || locked) builder.setContentTitle(texts.getString(R.string.transfer_running)).setProgress(100, 0, true)
        else {
            builder.setContentTitle(texts.getString(if (transfer.upload) R.string.transfer_uploading else R.string.transfer_downloading, shownName(transfer.name)))
            if (transfer.count > 1) builder.setContentText(texts.getString(R.string.transfer_position, transfer.index + 1, transfer.count))
        }
        transfer?.fraction?.let { builder.setProgress(100, (it * 100).toInt(), false) }
        val cancel = PendingIntent.getBroadcast(context, 0, Intent(context, CancelTransfers::class.java), PendingIntent.FLAG_IMMUTABLE)
        return builder.addAction(R.drawable.ic_x, texts.getString(R.string.transfer_cancel), cancel).build()
    }

    private fun showResult(result: TransferResult) {
        // Wer die App offen hat, sieht das Ergebnis dort.
        if (result.cancelled || appVisible) return
        val texts = context.inAppLanguage()
        val done = texts.resources.getQuantityString(if (result.upload) R.plurals.transfer_uploaded else R.plurals.transfer_downloaded, result.done, result.done)
        val failed = result.failed.isNotEmpty()
        finished(
            "result/${result.id}", texts, if (failed) texts.getString(R.string.transfer_failed) else done,
            if (failed) result.failed.take(3).joinToString(", ", transform = ::shownName) + ": " + fileFailureText(result.failure, texts) else null,
        )
    }

    // Container-Updates

    private fun keepUpdates(running: List<ContainerUpdates.Running>) {
        if (running.isEmpty()) {
            compat.cancel(UPDATE, ID)
            return UpdateJob.finish(jobs)
        }
        val texts = context.inAppLanguage()
        val name = running.singleOrNull()?.action?.singleContainer
        val title = when {
            locked -> texts.getString(R.string.work_running)
            name != null -> texts.getString(R.string.update_running, name)
            else -> texts.getString(R.string.update_running_all)
        }
        post(UPDATE, ongoing(texts).setContentTitle(title).setContentText(running.first().server.name.takeUnless { locked }).setProgress(0, 0, true).build())
        if (UpdateJob.isRunning || jobs.getPendingJob(UPDATE_JOB) != null) return
        val job = JobInfo.Builder(UPDATE_JOB, ComponentName(context, UpdateJob::class.java)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) job.setExpedited(true) else job.setOverrideDeadline(0)
        runCatching { jobs.schedule(job.build()) }
    }

    private fun showUpdate(update: ContainerUpdates.Finished) {
        if (appVisible) return
        val texts = context.inAppLanguage()
        val name = update.action.singleContainer
        val failure = update.result.failure
        val failed = failure != null || update.result.batch?.failed?.isNotEmpty() == true
        val unknown = failure is ApiFailure.OutcomeUnknown || failure is ApiFailure.Timeout || failure is ApiFailure.Unreachable
        finished(
            "update/${update.server.id}/${update.action.target}", texts,
            when {
                unknown -> texts.getString(R.string.update_unknown)
                failed -> if (name != null) texts.getString(R.string.update_failed, name) else texts.getString(R.string.update_failed_all)
                else -> if (name != null) texts.getString(R.string.update_finished, name) else texts.getString(R.string.update_finished_all)
            },
            when {
                unknown -> texts.getString(R.string.update_unknown_text)
                failed -> listOfNotNull(update.result.batch?.failed?.joinToString(", "), failure?.text(texts)).joinToString(": ")
                else -> update.server.name
            },
        )
    }

    // Meldungen

    private fun ongoing(texts: Context) = builder(texts).setOngoing(true).setOnlyAlertOnce(true).setSilent(true)
        .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)

    private fun finished(tag: String, texts: Context, title: String, text: String?) = post(
        tag,
        if (locked) builder(texts).setContentTitle(texts.getString(R.string.work_finished)).setAutoCancel(true).build()
        else builder(texts).setContentTitle(title).setContentText(text).setStyle(NotificationCompat.BigTextStyle().bigText(text)).setAutoCancel(true).build(),
    )

    private fun builder(texts: Context): NotificationCompat.Builder {
        compat.createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL, NotificationManagerCompat.IMPORTANCE_LOW).setName(texts.getString(R.string.transfer_channel)).build(),
        )
        val open = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java).setAction(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE,
        )
        val neutral = NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_hard_drives).setContentTitle(texts.getString(R.string.work_running)).build()
        return NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_hard_drives).setColor(ORANGE).setContentIntent(open)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(neutral)
    }

    // Ohne das Recht zeigt Android einfach nichts, die Arbeit läuft trotzdem.
    @SuppressLint("MissingPermission", "NotificationPermission")
    private fun post(tag: String?, notification: Notification, id: Int = ID) {
        if (compat.areNotificationsEnabled()) compat.notify(tag, id, notification)
    }

    internal companion object {
        const val UPDATE_JOB = 5
        private const val FIRST_TRANSFER_JOB = 1000
        private const val CHANNEL = "work"
        private const val ID = 2
        private const val UPDATE = "update"
        private const val PROGRESS_MILLIS = 700L
        private const val ORANGE = 0xFFFF8C2F.toInt()

        fun transferJob(id: Long) = FIRST_TRANSFER_JOB + (id % 1000).toInt()

        /** Dieselbe Meldung, die auch der Auftrag oder Dienst zeigt. Der Dienst hat nur eine. */
        fun notificationId(id: Long) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) transferJob(id) else SERVICE_ID
        const val SERVICE_ID = 3
    }
}

private val Context.raidboard get() = applicationContext as RaidboardApplication

/** „Abbrechen“ in der Statusleiste. */
class CancelTransfers : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = context.raidboard.container.transfers.cancel()
}

/** Hält die App ab Android 14 am Leben, solange eine Übertragung läuft. Übertragen wird in [io.github.phil1998n.raidboard.transfer.Transfers]. */
@RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
class TransferJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val container = raidboard.container
        val transfer = container.transfers.active.value.firstOrNull { OngoingWork.transferJob(it.id) == params.jobId }
        // Nach einem Neustart der App gibt es die Übertragung nicht mehr.
            ?: return false
        running[params.jobId] = this to params
        setNotification(params, OngoingWork.notificationId(transfer.id), raidboard.work.transferNotification(transfer), JOB_END_NOTIFICATION_POLICY_REMOVE)
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        running.remove(params.jobId)
        // Beendet jemand sie in Android, soll sie auch wirklich enden. Sonst läuft sie weiter, solange Android die App lässt.
        if (params.stopReason == JobParameters.STOP_REASON_USER) raidboard.container.transfers.cancel()
        return false
    }

    internal companion object {
        private val running = ConcurrentHashMap<Int, Pair<TransferJob, JobParameters>>()
        val isRunning: Boolean get() = running.isNotEmpty()

        fun finishAllExcept(active: Set<Long>, jobs: JobScheduler) {
            val kept = active.map(OngoingWork::transferJob).toSet()
            running.keys.filter { it !in kept }.forEach { id -> running.remove(id)?.let { (service, params) -> service.jobFinished(params, false) } }
            jobs.allPendingJobs.filter { it.service.className == TransferJob::class.java.name && it.id !in kept }.forEach { jobs.cancel(it.id) }
        }
    }
}

/** Dasselbe bis Android 13. Auf neueren Geräten ist der Dienst im Manifest ausgeschaltet. */
class TransferService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    // Einen Typ verlangt erst Android 14, und dort gibt es diesen Dienst nicht.
    @SuppressLint("ForegroundServiceType")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val transfers = raidboard.container.transfers
        startForeground(OngoingWork.SERVICE_ID, raidboard.work.transferNotification(transfers.current.value))
        current = this to startId
        // Eine kleine Datei ist oft schon übertragen, bevor Android den Dienst startet.
        if (transfers.active.value.isEmpty()) finish()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (current?.first === this) current = null
    }

    internal companion object {
        private var current: Pair<TransferService, Int>? = null

        /**
         * Beendet nur, was sich schon als Vordergrunddienst gemeldet hat. Hielte die App einen angeforderten Start vorher auf,
         * ließe Android sie abstürzen. Wartet noch einer, bewirkt die ältere Nummer nichts, und er beendet sich selbst.
         */
        fun finish() {
            current?.let { (service, startId) -> service.stopSelf(startId) }
        }
    }
}

/** Gibt Container-Updates nach dem Verlassen der App rund zehn Minuten. Danach aktualisiert der Server allein weiter. */
class UpdateJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        if (raidboard.container.updates.running.value.isEmpty()) return false
        current = this to params
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        current = null
        return false
    }

    internal companion object {
        @Volatile private var current: Pair<UpdateJob, JobParameters>? = null
        val isRunning get() = current != null

        fun finish(jobs: JobScheduler) {
            current?.let { (service, params) -> service.jobFinished(params, false) } ?: jobs.cancel(OngoingWork.UPDATE_JOB)
            current = null
        }
    }
}
