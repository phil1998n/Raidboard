// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.navigation

import android.content.ActivityNotFoundException
import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.data.ServerConnection
import io.github.phil1998n.raidboard.domain.FileEntry
import io.github.phil1998n.raidboard.domain.FilePath
import io.github.phil1998n.raidboard.transfer.SharedCopies
import io.github.phil1998n.raidboard.transfer.TransferResult
import io.github.phil1998n.raidboard.transfer.downloadInto
import io.github.phil1998n.raidboard.transfer.downloadTo
import io.github.phil1998n.raidboard.transfer.mimeType
import io.github.phil1998n.raidboard.transfer.uploadSource
import io.github.phil1998n.raidboard.ui.components.ProtectScreen
import io.github.phil1998n.raidboard.ui.screens.admin.AdminPages
import io.github.phil1998n.raidboard.ui.screens.admin.SshConnectScreen
import io.github.phil1998n.raidboard.ui.screens.admin.TerminalActions
import io.github.phil1998n.raidboard.ui.screens.files.FilesActions
import io.github.phil1998n.raidboard.ui.screens.files.FilesScreen
import io.github.phil1998n.raidboard.ui.screens.files.fileFailureText
import io.github.phil1998n.raidboard.ui.screens.files.isImage
import io.github.phil1998n.raidboard.ui.screens.files.shownName
import io.github.phil1998n.raidboard.ui.state.Carried
import io.github.phil1998n.raidboard.ui.state.FilesEvent
import io.github.phil1998n.raidboard.ui.state.FilesViewModel
import io.github.phil1998n.raidboard.ui.state.TerminalState
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Eine Kopie, die nach dem Laden in einer anderen App aufgehen soll. */
private class Handover(val copy: File, val share: Boolean)

@Composable
internal fun FilesPage(context: AdminContext, connection: ServerConnection) {
    val transfers = context.container.transfers
    val viewModel = viewModel(key = "files") { FilesViewModel(connection, transfers, context.container.scope) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    // Sofort, damit bei schnellem Tippen in der Suche keine Zeichen verloren gehen.
    val ui by viewModel.ui.collectAsStateWithLifecycle(context = Dispatchers.Main.immediate)
    val transfer by transfers.current.collectAsStateWithLifecycle()
    val android = LocalContext.current
    val current by rememberUpdatedState(android)
    val scope = rememberCoroutineScope()
    val leave = leave(context.nav)
    LifecycleStartEffect(viewModel) {
        viewModel.returned()
        onStopOrDispose { viewModel.left() }
    }

    val handovers = remember { mutableStateMapOf<Long, Handover>() }
    var ready by remember { mutableStateOf<Handover?>(null) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(viewModel) { viewModel.events.collect { context.showMessage(text(it, current) ?: return@collect) } }
    LaunchedEffect(viewModel) {
        transfers.results.collect { result ->
            if (result.serverId != connection.server.id) return@collect
            val handover = handovers.remove(result.id)
            if (handover != null && result.done > 0) ready = handover
            else context.showMessage(text(result, current))
            if (result.upload && result.folder == viewModel.ui.value.folder) viewModel.reload()
        }
    }
    // Aus dem Hintergrund darf keine App eine andere öffnen. Dann geht die Datei bei der Rückkehr auf.
    LaunchedEffect(ready) {
        val handover = ready ?: return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            if (ready == null) return@repeatOnLifecycle
            ready = null
            try {
                current.startActivity(SharedCopies.intent(current, handover.copy, handover.share))
            } catch (_: ActivityNotFoundException) {
                context.showMessage(current.getString(R.string.files_no_app))
            }
        }
    }

    // Aus einer anderen App geteilt. Namen und Größen kommen von dort und können dauern.
    val shared by context.container.filesToUpload.collectAsStateWithLifecycle()
    LaunchedEffect(shared) {
        val files = shared ?: return@LaunchedEffect
        val sources = withContext(Dispatchers.IO) { files.map { android.contentResolver.uploadSource(it, FALLBACK_NAME) } }
        viewModel.carry(Carried.Sending(sources))
        context.container.uploadLater(null)
    }

    // Vor der ersten Übertragung, denn der Fortschritt steht in der Statusleiste. Ein Nein ändert sonst nichts.
    val withNotice = { start: () -> Unit -> context.platform.askForNotifications(start) }
    val upload = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { files ->
        if (files.isNotEmpty()) scope.launch {
            val sources = withContext(Dispatchers.IO) { files.map { android.contentResolver.uploadSource(it, FALLBACK_NAME) } }
            withNotice { viewModel.upload(sources) }
        }
    }
    // Die Auswahl überlebt die Dateiauswahl von Android nur im Speicher. Ohne sie passiert einfach nichts.
    var toDownload by remember { mutableStateOf<List<Pair<FilePath, FileEntry>>>(emptyList()) }
    val saveOne = rememberLauncherForActivityResult(CreateFile) { target ->
        val (path, entry) = toDownload.firstOrNull() ?: return@rememberLauncherForActivityResult
        if (target != null) withNotice { viewModel.download(listOf(android.contentResolver.downloadTo(target, path, entry.sizeBytes))) }
    }
    val saveMany = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { tree ->
        if (tree != null) withNotice {
            viewModel.download(toDownload.map { (path, entry) -> android.contentResolver.downloadInto(tree, path, entry.sizeBytes) })
            viewModel.select(null)
        }
    }
    fun <T> picking(launch: () -> T) = try {
        launch()
        Unit
    } catch (_: ActivityNotFoundException) {
        context.showMessage(current.getString(R.string.files_no_app))
    }

    val handOver = { path: FilePath, entry: FileEntry, share: Boolean ->
        if (!SharedCopies.hasSpaceFor(android, entry.sizeBytes)) context.showMessage(current.getString(R.string.files_phone_full))
        else {
            val copy = SharedCopies.file(android, entry.name)
            viewModel.download(listOf(SharedCopies.download(copy, path, entry.sizeBytes)))?.let { handovers[it] = Handover(copy, share) }
            Unit
        }
    }

    if (state !is TerminalState.Files) {
        val title = stringResource(AdminPages.managementAccess.title)
        return SshConnectScreen(
            connection.server.name, stringResource(R.string.files), state,
            TerminalActions(
                viewModel::connect, viewModel::signIn, viewModel::trustHost, viewModel::setPort,
                onTurnOnSsh = { context.nav.navigate(WebUiRoute(AdminPages.managementAccess.path, title)) }, onSaveLog = {}, onBack = leave,
            ),
        )
    }
    // In Konfigurationsdateien stehen oft Passwörter.
    if (ui.preview != null && !connection.server.isDemo) ProtectScreen(context.platform::protectScreen)
    FilesScreen(
        ui, transfer?.takeIf { it.serverId == connection.server.id },
        FilesActions(
            onOpenFolder = viewModel::openFolder,
            onPreview = { path, entry -> viewModel.preview(path, entry.sizeBytes, entry.isImage) },
            onOpenWith = { path, entry -> handOver(path, entry, false) },
            onShare = { path, entry -> handOver(path, entry, true) },
            onDownload = { chosen ->
                toDownload = chosen
                when {
                    chosen.any { it.second.kind != FileEntry.Kind.FILE } -> context.showMessage(current.getString(R.string.files_no_folders))
                    chosen.size == 1 -> picking { saveOne.launch(FilePath.cleanName(chosen.single().second.name, FALLBACK_NAME)) }
                    else -> picking { saveMany.launch(null) }
                }
            },
            onUpload = { picking { upload.launch(arrayOf("*/*")) } },
            onCreateFolder = viewModel::createFolder,
            onRename = viewModel::rename,
            onMove = { viewModel.carry(Carried.Moving(it)) },
            onTrash = viewModel::moveToTrash,
            onOpenTrash = viewModel::openTrash,
            onRestore = viewModel::restore,
            onDeleteForever = viewModel::deleteForever,
            onDrop = { if (ui.carried is Carried.Sending) withNotice(viewModel::drop) else viewModel.drop() },
            onCancelCarry = { viewModel.carry(null) },
            onSort = viewModel::setSort,
            onQuery = viewModel::setQuery,
            onSelect = viewModel::select,
            onToggle = viewModel::toggle,
            onCancelTransfer = { transfer?.let { transfers.cancel(it.id) } },
            onRetry = viewModel::reload,
            onBack = { if (!viewModel.back()) leave() },
        ),
    )
}

private const val FALLBACK_NAME = "file"

/** Schlägt den Typ nach der Endung vor, sonst hängt Android an manche Namen eine zweite an. */
private object CreateFile : ActivityResultContracts.CreateDocument("*/*") {
    override fun createIntent(context: Context, input: String) = super.createIntent(context, input).setType(mimeType(input))
}

private fun text(event: FilesEvent, context: Context): String? = when (event) {
    is FilesEvent.Failed -> fileFailureText(event.failure, context)
    is FilesEvent.Partly -> listOfNotNull(
        context.getString(R.string.files_partly, event.done, event.done + event.failed.size, event.failed.take(3).joinToString(", ", transform = ::shownName)),
        fileFailureText(event.failure, context),
        if (event.copied) context.getString(R.string.files_moved_copied) else null,
    ).joinToString(" ")
    is FilesEvent.Trashed -> context.resources.getQuantityString(R.plurals.files_trashed, event.count, event.count)
    is FilesEvent.Moved -> context.resources.getQuantityString(R.plurals.files_moved, event.count, event.count) +
        if (event.copied) " " + context.getString(R.string.files_moved_copied) else ""
    is FilesEvent.Restored -> context.getString(R.string.files_restored, event.path.parts.joinToString("/", transform = ::shownName))
    FilesEvent.Done -> context.getString(R.string.files_done)
    FilesEvent.KeyNotInstalled -> context.getString(R.string.ssh_key_failed)
    is FilesEvent.NoPreview -> context.getString(R.string.files_no_preview)
}

private fun text(result: TransferResult, context: Context): String = when {
    result.cancelled -> context.getString(R.string.transfer_cancelled)
    result.failed.isEmpty() -> context.resources.getQuantityString(if (result.upload) R.plurals.transfer_uploaded else R.plurals.transfer_downloaded, result.done, result.done)
    result.done + result.failed.size == 1 -> fileFailureText(result.failure, context)
    else -> context.getString(R.string.files_partly, result.done, result.done + result.failed.size, result.failed.take(3).joinToString(", ", transform = ::shownName)) +
        " " + fileFailureText(result.failure, context)
}
