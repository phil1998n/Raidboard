// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.app.job.JobScheduler
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.github.phil1998n.raidboard.data.ActionResult
import io.github.phil1998n.raidboard.data.ssh.DemoFiles
import io.github.phil1998n.raidboard.domain.ApiFailure
import io.github.phil1998n.raidboard.domain.FileFailure
import io.github.phil1998n.raidboard.domain.FilePath
import io.github.phil1998n.raidboard.domain.FileSession
import io.github.phil1998n.raidboard.domain.Server
import io.github.phil1998n.raidboard.domain.ServerAction
import io.github.phil1998n.raidboard.domain.ServerAddress
import io.github.phil1998n.raidboard.transfer.DownloadItem
import io.github.phil1998n.raidboard.transfer.SharedFiles
import io.github.phil1998n.raidboard.transfer.TransferResult
import io.github.phil1998n.raidboard.transfer.Transfers
import io.github.phil1998n.raidboard.transfer.UploadSource
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowLooper

/** Übertragungen und Container-Updates, die ohne sichtbare App weiterlaufen. */
@RunWith(AndroidJUnit4::class)
class OngoingWorkTest {
    private val app: RaidboardApplication = ApplicationProvider.getApplicationContext()
    private val container = app.container
    private val manager = app.getSystemService(NotificationManager::class.java)
    private val server = Server("1", "Tower", ServerAddress("https://127.0.0.1:1"), apiKey = "k")
    private val update = ServerAction.ContainerAction("c1", "jellyfin", ServerAction.ContainerAction.Kind.UPDATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @Before fun start() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        runBlocking { container.store.load(); container.store.setLockEnabled(false) }
    }

    @After fun stop() {
        scope.cancel()
        container.updates.running.value = emptyList()
        runBlocking { container.store.setLockEnabled(false) }
    }

    private fun titles() = manager.activeNotifications.map { it.notification.extras.getCharSequence(Notification.EXTRA_TITLE).toString() }
    private fun until(message: String, done: () -> Boolean) {
        repeat(500) {
            ShadowLooper.idleMainLooper()
            if (done()) return
            Thread.sleep(10)
        }
        fail("$message: ${titles()}")
    }

    @Test fun anUpdateStaysVisibleUntilItEnds() {
        container.updates.report(server, ServerAction.StopArray, null)
        container.updates.report(server, update, null)
        until("läuft") { titles() == listOf("Updating jellyfin") }
        assertTrue(manager.activeNotifications.single().isOngoing)
        assertTrue(app.getSystemService(JobScheduler::class.java).allPendingJobs.any { it.id == 5 })
        container.updates.report(server, update, ActionResult(update, null))
        until("fertig") { titles() == listOf("jellyfin updated") }
        container.updates.report(server, update, null)
        container.updates.report(server, update, ActionResult(update, ApiFailure.OutcomeUnknown()))
        until("ungewiss") { titles().singleOrNull()?.contains("may still be running") == true }
    }

    @Test fun withTheAppLockNoNamesAppear() {
        runBlocking { container.store.setLockEnabled(true) }
        container.updates.report(server, update, null)
        until("läuft") { titles().isNotEmpty() }
        container.updates.report(server, update, ActionResult(update, ApiFailure.Timeout()))
        until("fertig") { titles() == listOf("Raidboard is done") }
        val all = manager.activeNotifications.joinToString { it.notification.extras.toString() + it.notification.publicVersion?.extras }
        listOf("jellyfin", "Tower").forEach { assertFalse(it, it in all) }
    }

    /** Eine Sitzung, deren Hochladen erst nach [gate] weitergeht. */
    private class Slow(val gate: CompletableDeferred<Unit>, private val files: DemoFiles = DemoFiles()) : FileSession by files {
        val closed = AtomicInteger()
        override suspend fun upload(folder: FilePath, name: String, source: InputStream, onProgress: (Long) -> Unit): String {
            gate.await()
            if (name == "voll") throw FileFailure.NoSpace()
            return files.upload(folder, name, source, onProgress)
        }
        override suspend fun close() {
            closed.incrementAndGet()
        }
    }

    private val media = FilePath(listOf("media"))
    private fun source(name: String) = UploadSource(name, 5) { "hallo".byteInputStream() }

    private suspend fun Transfers.resultOf(start: () -> Long?): TransferResult = coroutineScope {
        val all = async(start = CoroutineStart.UNDISPATCHED) { results.first() }
        assertNotNull(start())
        withTimeout(10_000) { all.await() }
    }

    @Test fun transfersKeepTheConnectionAndReportWhatFailed() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val slow = Slow(gate)
        val shared = SharedFiles(slow, scope)
        val transfers = Transfers(scope)
        val result = transfers.resultOf {
            transfers.upload("1", shared, media, listOf(source("a"), source("Movies"), source("voll"), source("b"))).also {
                shared.release()
                assertEquals("die Übertragung hält sie offen", 0, slow.closed.get())
                assertEquals(4, transfers.active.value.single().count)
                gate.complete(Unit)
            }
        }
        // „Movies“ gibt es schon, das bekommt eine Zahl. Ohne Platz scheitert auch der Rest.
        assertEquals(2, result.done)
        assertEquals(listOf("voll", "b"), result.failed)
        assertTrue(result.failure is FileFailure.NoSpace)
        withTimeout(5_000) { while (slow.closed.get() == 0) delay(5) }
        assertEquals(1, slow.closed.get())
        assertNull("danach geht nichts mehr", transfers.upload("1", shared, media, listOf(source("c"))))
        assertNull(transfers.current.value)
    }

    @Test fun cancellingRemovesHalfFilesAndTheWaitingOnes() = runBlocking {
        val gate = CompletableDeferred<Unit>()
        val shared = SharedFiles(Slow(gate), scope)
        val transfers = Transfers(scope)
        val discarded = AtomicInteger()
        val first = transfers.resultOf {
            transfers.upload("1", shared, media, listOf(source("a")))
            transfers.download("2", shared, listOf(DownloadItem(FilePath(listOf("documents", "gibtsnicht")), 5, null, { discarded.incrementAndGet() }) { ByteArrayOutputStream() }))
            transfers.cancelFor("1")
            1L
        }
        assertTrue(first.cancelled && first.serverId == "1")
        withTimeout(5_000) { transfers.active.first { it.isEmpty() } }
        assertEquals("eine unvollständige Datei bleibt nicht liegen", 1, discarded.get())
    }

    @Test fun viewOnlyStopsTransfersToo() = runBlocking {
        val transfers = Transfers(scope) { true }
        val shared = SharedFiles(DemoFiles(), scope)
        val result = transfers.resultOf { transfers.upload("1", shared, media, listOf(source("a"))) }
        assertTrue(result.done == 0 && result.failure is FileFailure.Protected)
    }
}
