// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.ui.screens.files

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.domain.FileEntry
import io.github.phil1998n.raidboard.domain.FileFailure
import io.github.phil1998n.raidboard.domain.FilePath
import io.github.phil1998n.raidboard.domain.TrashEntry
import io.github.phil1998n.raidboard.transfer.Transfer
import io.github.phil1998n.raidboard.ui.components.*
import io.github.phil1998n.raidboard.ui.screens.setup.InputField
import io.github.phil1998n.raidboard.ui.state.Carried
import io.github.phil1998n.raidboard.ui.state.FilePreview
import io.github.phil1998n.raidboard.ui.state.FileSort
import io.github.phil1998n.raidboard.ui.state.FilesUiState
import io.github.phil1998n.raidboard.ui.theme.Ink
import io.github.phil1998n.raidboard.ui.theme.Orange
import io.github.phil1998n.raidboard.ui.theme.Raid
import java.nio.ByteBuffer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

class FilesActions(
    val onOpenFolder: (FilePath) -> Unit,
    /** Tipp auf eine Datei, die Raidboard selbst zeigen kann. */
    val onPreview: (FilePath, FileEntry) -> Unit,
    val onOpenWith: (FilePath, FileEntry) -> Unit,
    val onShare: (FilePath, FileEntry) -> Unit,
    val onDownload: (List<Pair<FilePath, FileEntry>>) -> Unit,
    val onUpload: () -> Unit,
    val onCreateFolder: (String) -> Unit,
    val onRename: (FilePath, String) -> Unit,
    val onMove: (List<FilePath>) -> Unit,
    val onTrash: (List<FilePath>) -> Unit,
    val onOpenTrash: () -> Unit,
    val onRestore: (TrashEntry) -> Unit,
    val onDeleteForever: (List<TrashEntry>) -> Unit,
    val onDrop: () -> Unit,
    val onCancelCarry: () -> Unit,
    val onSort: (FileSort) -> Unit,
    val onQuery: (String) -> Unit,
    val onSelect: (Set<String>?) -> Unit,
    val onToggle: (String) -> Unit,
    val onCancelTransfer: () -> Unit,
    val onRetry: () -> Unit,
    /** Eine Ebene zurück, von der obersten aus von der Seite herunter. */
    val onBack: () -> Unit,
)

private val IMAGES = setOf("jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "avif")
private val BINARY = setOf(
    "mkv", "mp4", "avi", "mov", "webm", "ts", "m4v", "mp3", "flac", "m4a", "aac", "ogg", "opus", "wav", "zip", "rar", "7z", "gz", "tar", "zst", "xz", "bz2",
    "iso", "img", "qcow2", "vdi", "pdf", "docx", "xlsx", "pptx", "odt", "ods", "epub", "db", "sqlite", "apk", "exe", "bin", "tiff", "tif", "psd", "raw", "cr2", "nef", "dng", "jar",
)
private const val MAX_IMAGE = 25L * 1024 * 1024

private val FileEntry.ending get() = name.substringAfterLast('.', "").lowercase()
val FileEntry.isImage get() = ending in IMAGES
private val FileEntry.canPreview get() = kind == FileEntry.Kind.FILE && isUsable && (if (isImage) (sizeBytes ?: 0) <= MAX_IMAGE else ending !in BINARY)

/** Unsichtbare Zeichen im Namen könnten eine andere Endung vortäuschen. */
fun shownName(name: String) = name.map { if (it.isISOControl() || it in '\u200B'..'\u200F' || it in '\u202A'..'\u202E' || it in '\u2066'..'\u2069') '\uFFFD' else it }.joinToString("")

@Composable
fun fileFailureText(failure: Throwable?): String = fileFailureText(failure, LocalContext.current)

fun fileFailureText(failure: Throwable?, context: Context): String = when (failure) {
    is FileFailure.NotFound -> context.getString(R.string.files_not_found)
    is FileFailure.Exists -> context.getString(R.string.files_exists)
    is FileFailure.Outside -> context.getString(R.string.files_outside)
    is FileFailure.NotMounted -> context.getString(R.string.files_not_mounted)
    is FileFailure.NoSpace -> context.getString(R.string.files_no_space)
    is FileFailure.Protected -> context.getString(R.string.files_protected)
    is FileFailure.BadName -> context.getString(R.string.files_bad_name)
    is FileFailure.OtherDrive -> context.getString(R.string.files_other_drive)
    is FileFailure.Changed -> context.getString(R.string.files_changed)
    is FileFailure.InTrash -> context.getString(R.string.files_in_trash)
    is FileFailure.Lost -> context.getString(R.string.files_lost)
    is FileFailure.Other -> context.getString(R.string.files_failed, failure.detail)
    else -> context.getString(R.string.files_source_failed)
}

@Composable
fun FilesScreen(state: FilesUiState, transfer: Transfer?, actions: FilesActions, modifier: Modifier = Modifier) {
    BackHandler(state.preview != null || state.inTrash || state.selection != null || !state.folder.isRoot, actions.onBack)
    // Damit die Liste nach dem Zurückgehen wieder dort steht, wo sie war.
    val saved = rememberSaveableStateHolder()
    when {
        state.preview != null -> PreviewScreen(state.preview, actions, modifier)
        state.inTrash -> TrashScreen(state, actions, modifier)
        else -> saved.SaveableStateProvider(state.folder.parts.joinToString("/")) { FolderScreen(state, transfer, actions, modifier) }
    }
}

private sealed interface Dialog {
    data object Sort : Dialog
    data object More : Dialog
    data object NewFolder : Dialog
    data class Entry(val entry: FileEntry) : Dialog
    data class Rename(val entry: FileEntry) : Dialog
    data class Trash(val entries: List<FileEntry>) : Dialog
}

@Composable
private fun FolderScreen(state: FilesUiState, transfer: Transfer?, actions: FilesActions, modifier: Modifier) {
    var dialog by remember { mutableStateOf<Dialog?>(null) }
    val selecting = state.selection != null
    val shown = remember(state.entries, state.sort, state.query) { state.shown }
    val bottomBar = selecting || state.carried != null
    Box(modifier.fillMaxSize()) {
        ScreenList(Modifier.imePadding(), bottomSpace = if (bottomBar) 110.dp else 0.dp) {
            block("header") {
                if (selecting) ScreenHeader(
                    pluralStringResource(R.plurals.selected, state.chosen.size, state.chosen.size), stringResource(R.string.files_select_hint),
                ) { RoundButton(R.drawable.ic_x, stringResource(R.string.select_end), { actions.onSelect(null) }) }
                else SubpageHeader(if (state.folder.isRoot) stringResource(R.string.files) else shownName(state.folder.name), actions.onBack) {
                    if (state.carried == null) RoundButton(R.drawable.ic_dots_three, stringResource(R.string.files_more_actions), { dialog = Dialog.More })
                }
            }
            if (state.folder.parts.size > 1) block("way") { Way(state.folder, actions.onOpenFolder) }
            if (transfer != null) block("transfer") { TransferCard(transfer, actions.onCancelTransfer) }
            if (state.folder.isReadOnly) block("readOnly") { Hint(stringResource(R.string.files_read_only)) }
            else if (state.folder.needsCare && state.folder.isShare) block("care") { Hint(stringResource(R.string.files_care)) }
            if (state.canChange && !selecting && state.carried == null) block("actions") {
                // Bei großer Schrift untereinander, sonst bräche der Text mitten im Wort um.
                val large = LocalDensity.current.fontScale > 1.3f
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val place = if (large) Modifier.fillMaxWidth() else Modifier.weight(1f)
                    SoftButton(stringResource(R.string.files_upload), actions.onUpload, place, R.drawable.ic_upload_simple, container = Raid.colors.card)
                    SoftButton(
                        stringResource(R.string.files_new_folder), { dialog = Dialog.NewFolder }, place, R.drawable.ic_folder_plus,
                        container = Raid.colors.card, enabled = !state.busy,
                    )
                }
            }
            if (!state.entries.isNullOrEmpty()) block("search") {
                SearchField(
                    state.query, actions.onQuery, stringResource(R.string.files_search), stringResource(R.string.files_sort), state.sort != FileSort.NAME,
                ) { dialog = Dialog.Sort }
            }
            if (state.failure != null) block("failure") {
                MessageCard(R.drawable.ic_warning, null, fileFailureText(state.failure)) {
                    PillButton(stringResource(R.string.retry), actions.onRetry, icon = R.drawable.ic_arrow_clockwise)
                }
            } else if (state.entries == null) block("loading") { LoadingCard() }
            else if (state.entries.isEmpty()) block("empty") { MessageCard(R.drawable.ic_folder, null, stringResource(R.string.files_empty)) }
            else if (shown.isEmpty()) block("noMatch") { MessageCard(R.drawable.ic_magnifying_glass, null, stringResource(R.string.no_match)) }
            entries(shown, state, actions) { dialog = Dialog.Entry(it) }
        }
        if (state.busy) CircularProgressIndicator(Modifier.align(Alignment.Center).size(52.dp), Orange, 4.dp, Raid.colors.soft)
        val barPlace = Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Bottom)).padding(bottom = 10.dp)
        if (selecting) SelectionBar(state, actions, barPlace) { dialog = Dialog.Trash(state.chosen) }
        else if (state.carried != null) CarryBar(state, state.carried, actions, barPlace)
    }
    val close = { dialog = null }
    when (val open = dialog) {
        null -> Unit
        Dialog.Sort -> ActionSheet(
            stringResource(R.string.files_sort),
            FileSort.entries.map { sort ->
                val label = when (sort) {
                    FileSort.NAME -> R.string.files_sort_name
                    FileSort.NEWEST -> R.string.files_sort_newest
                    FileSort.LARGEST -> R.string.files_sort_largest
                }
                SheetAction(if (sort == state.sort) R.drawable.ic_check else R.drawable.ic_sliders_horizontal, stringResource(label)) { actions.onSort(sort) }
            },
            close,
        )
        Dialog.More -> ActionSheet(
            stringResource(R.string.files_more_actions),
            listOfNotNull(
                SheetAction(R.drawable.ic_check, stringResource(R.string.select_several)) { actions.onSelect(emptySet()) }
                    .takeIf { !state.folder.isRoot && !state.entries.isNullOrEmpty() },
                SheetAction(R.drawable.ic_arrow_clockwise, stringResource(R.string.files_refresh), onClick = actions.onRetry),
                SheetAction(R.drawable.ic_trash, stringResource(R.string.files_trash), onClick = actions.onOpenTrash),
            ),
            close,
        )
        Dialog.NewFolder -> NameSheet(stringResource(R.string.files_new_folder), "", stringResource(R.string.files_create), state.folder, actions.onCreateFolder, close)
        is Dialog.Rename -> NameSheet(
            stringResource(R.string.files_rename), open.entry.name, stringResource(R.string.files_rename), state.folder,
            { actions.onRename(state.folder.child(open.entry.name), it) }, close,
        )
        is Dialog.Trash -> ConfirmSheet(
            pluralStringResource(R.plurals.files_trash_title, open.entries.size, open.entries.size),
            // Bei vielen genügt der Anfang, die Zahl steht darüber.
            open.entries.take(5).joinToString(", ") { shownName(it.name) } + (if (open.entries.size > 5) ", …" else "") + "\n\n" + stringResource(R.string.files_to_trash_text),
            stringResource(R.string.files_to_trash), { close(); actions.onTrash(open.entries.map { state.folder.child(it.name) }) }, close, R.drawable.ic_trash, danger = true,
        )
        is Dialog.Entry -> EntrySheet(open.entry, state, actions, close, { dialog = Dialog.Rename(open.entry) }) { dialog = Dialog.Trash(listOf(open.entry)) }
    }
}

private fun LazyListScope.entries(shown: List<FileEntry>, state: FilesUiState, actions: FilesActions, onMore: (FileEntry) -> Unit) =
    // Nur ein lesbarer Name ist sicher eindeutig.
    itemsIndexed(shown, key = { index, entry -> if (entry.isUsable) "/" + entry.name else index }) { _, entry ->
        val path = if (entry.isUsable) state.folder.child(entry.name) else null
        val chosen = state.selection?.contains(entry.name)
        val open = {
            when {
                path == null -> Unit
                entry.kind == FileEntry.Kind.FOLDER -> actions.onOpenFolder(path)
                state.carried != null -> Unit
                entry.canPreview -> actions.onPreview(path, entry)
                else -> onMore(entry)
            }
        }
        val choosable = path != null && !state.folder.isRoot && state.carried == null
        EntryRow(entry, chosen, path != null && (state.carried == null || entry.kind == FileEntry.Kind.FOLDER), open, { actions.onToggle(entry.name) }, choosable) {
            if (choosable) onMore(entry)
        }
    }

@Composable
private fun EntryRow(entry: FileEntry, chosen: Boolean?, enabled: Boolean, onOpen: () -> Unit, onToggle: () -> Unit, choosable: Boolean, onMore: () -> Unit) = Box(Modifier.gutter()) {
    val folder = entry.kind == FileEntry.Kind.FOLDER
    val choice = when {
        chosen != null && choosable -> Modifier.toggleable(chosen, role = Role.Checkbox) { onToggle() }
        else -> Modifier.combinedClickable(
            enabled, role = Role.Button, onLongClickLabel = stringResource(R.string.select_several), onLongClick = if (choosable) onToggle else null, onClick = onOpen,
        )
    }
    IconRow(
        shownName(entry.name), entryText(entry),
        Modifier.alpha(if (enabled) 1f else .5f).clip(RoundedCornerShape(20.dp)).then(choice),
        leading = {
            if (folder) IconDisc(R.drawable.ic_folder, container = Orange, content = Ink)
            else IconDisc(if (entry.isLink) R.drawable.ic_link_simple else if (entry.isImage) R.drawable.ic_image else if (entry.canPreview) R.drawable.ic_file_text else R.drawable.ic_file)
        },
        trailing = {
            when {
                chosen == true -> IconDisc(R.drawable.ic_check, container = Orange, content = Ink, size = 32.dp)
                chosen == false && choosable -> Box(Modifier.size(32.dp).border(2.dp, Raid.colors.muted, CircleShape))
                choosable -> RoundButton(
                    R.drawable.ic_dots_three, stringResource(R.string.files_more, shownName(entry.name)), onMore,
                    container = Raid.colors.background, content = Raid.colors.muted, size = 48.dp,
                )
                folder -> RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 20.dp)
            }
        },
    )
}

@Composable
private fun entryText(entry: FileEntry): String = if (!entry.isUsable) stringResource(R.string.files_name_unreadable) else listOfNotNull(
    if (entry.isLink) stringResource(R.string.files_link) else null,
    entry.sizeBytes?.let { bytesText(it) },
    entry.modifiedAt?.let { dateTimeText(it) },
).joinToString(", ")

/** Der Weg hierher, zum Antippen. */
@Composable
private fun Way(folder: FilePath, onOpen: (FilePath) -> Unit) {
    val scroll = rememberScrollState()
    LaunchedEffect(folder, scroll.maxValue) { scroll.scrollTo(scroll.maxValue) }
    Row(Modifier.horizontalScroll(scroll), Arrangement.spacedBy(2.dp), Alignment.CenterVertically) {
        folder.parts.dropLast(1).forEachIndexed { index, name ->
            Box(
                Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(16.dp)).clickable(role = Role.Button) { onOpen(FilePath(folder.parts.take(index + 1))) }.padding(horizontal = 10.dp),
                Alignment.Center,
            ) { Text(shownName(name), color = Raid.colors.muted, style = MaterialTheme.typography.labelLarge) }
            RaidIcon(R.drawable.ic_caret_right, tint = Raid.colors.muted, size = 16.dp)
        }
        Text(shownName(folder.name), Modifier.padding(horizontal = 10.dp), style = MaterialTheme.typography.labelLarge)
    }
}

@Composable
private fun Hint(text: String) = RaidCard { IconRow(text, null, leading = { IconDisc(R.drawable.ic_warning) }) }

@Composable
fun TransferCard(transfer: Transfer, onCancel: () -> Unit) = RaidCard {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
            Text(
                stringResource(if (transfer.upload) R.string.transfer_uploading else R.string.transfer_downloading, shownName(transfer.name)),
                style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            Muted(
                listOfNotNull(
                    if (transfer.count > 1) stringResource(R.string.transfer_position, transfer.index + 1, transfer.count) else null,
                    transfer.totalBytes?.let { stringResource(R.string.transfer_amount, bytesText(transfer.doneBytes), bytesText(it)) } ?: bytesText(transfer.doneBytes),
                ).joinToString(", "),
            )
        }
        RoundButton(R.drawable.ic_x, stringResource(R.string.transfer_cancel), onCancel, container = Raid.colors.soft)
    }
    transfer.fraction?.let { Bar(it, percentText(it * 100.0), color = Orange) }
}

@Composable
private fun Floating(modifier: Modifier, content: @Composable ColumnScope.() -> Unit) = Column(
    modifier.padding(horizontal = 16.dp).widthIn(max = 480.dp).fillMaxWidth().softShadow(RoundedCornerShape(32.dp), Raid.colors.shadow)
        .clip(RoundedCornerShape(32.dp)).background(Raid.colors.card).padding(8.dp),
    content = content,
)

@Composable
private fun SelectionBar(state: FilesUiState, actions: FilesActions, modifier: Modifier, onTrash: () -> Unit) = Floating(modifier) {
    val chosen = state.chosen
    val paths = chosen.map { state.folder.child(it.name) }
    Row(Modifier.fillMaxWidth(), Arrangement.SpaceEvenly, Alignment.CenterVertically) {
        BarButton(R.drawable.ic_download_simple, R.string.files_download_short, chosen.isNotEmpty()) { actions.onDownload(paths.zip(chosen)) }
        BarButton(R.drawable.ic_folder, R.string.files_move, chosen.isNotEmpty() && state.canChange && !state.busy) { actions.onMove(paths) }
        BarButton(R.drawable.ic_trash, R.string.files_delete_short, chosen.isNotEmpty() && state.canChange && !state.busy, onTrash)
    }
}

@Composable
private fun RowScope.BarButton(icon: Int, label: Int, enabled: Boolean, onClick: () -> Unit) = Column(
    Modifier.weight(1f).alpha(if (enabled) 1f else .4f).clip(RoundedCornerShape(24.dp)).clickable(enabled, role = Role.Button, onClick = onClick).padding(vertical = 8.dp),
    Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally,
) {
    RaidIcon(icon)
    FittingText(stringResource(label), MaterialTheme.typography.labelSmall)
}

/** Schwebt beim Verschieben und beim Teilen aus anderen Apps unter jedem Ordner, bis das Ziel gefunden ist. */
@Composable
private fun CarryBar(state: FilesUiState, carried: Carried, actions: FilesActions, modifier: Modifier) = Floating(modifier) {
    val sending = carried is Carried.Sending
    Row(Modifier.fillMaxWidth().padding(start = 14.dp, bottom = 8.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(
                pluralStringResource(if (sending) R.plurals.files_to_upload else R.plurals.files_to_move, carried.count, carried.count),
                style = MaterialTheme.typography.titleMedium,
            )
            val otherShare = carried is Carried.Moving && state.canChange && carried.paths.any { it.share != state.folder.share }
            Muted(
                stringResource(
                    when {
                        state.folder.isRoot -> R.string.files_choose_share
                        !state.canChange -> R.string.files_protected
                        otherShare -> R.string.files_move_note
                        else -> R.string.files_choose_folder
                    },
                ),
            )
        }
        RoundButton(R.drawable.ic_x, stringResource(R.string.cancel), actions.onCancelCarry, container = Raid.colors.soft, size = 48.dp)
    }
    val intoItself = carried is Carried.Moving && carried.paths.any { state.folder.isInside(it) || it.parent == state.folder }
    PillButton(
        stringResource(if (sending) R.string.files_upload_here else R.string.files_move_here), actions.onDrop,
        icon = if (sending) R.drawable.ic_upload_simple else R.drawable.ic_check, enabled = state.canChange && !intoItself && !state.busy && state.entries != null,
    )
}

@Composable
private fun EntrySheet(entry: FileEntry, state: FilesUiState, actions: FilesActions, onDismiss: () -> Unit, onRename: () -> Unit, onTrash: () -> Unit) {
    val path = state.folder.child(entry.name)
    val file = entry.kind == FileEntry.Kind.FILE
    val change = state.canChange && !state.busy
    // Erst schließen, dann handeln: Umbenennen und Löschen öffnen selbst ein Blatt.
    ActionSheet(
        shownName(entry.name),
        listOfNotNull(
            if (entry.canPreview) SheetAction(R.drawable.ic_eye, stringResource(R.string.files_view)) { actions.onPreview(path, entry) } else null,
            if (file) SheetAction(R.drawable.ic_arrow_square_out, stringResource(R.string.files_open_with)) { actions.onOpenWith(path, entry) } else null,
            if (file) SheetAction(R.drawable.ic_share_network, stringResource(R.string.files_share)) { actions.onShare(path, entry) } else null,
            if (file) SheetAction(R.drawable.ic_download_simple, stringResource(R.string.files_download)) { actions.onDownload(listOf(path to entry)) } else null,
            if (change) SheetAction(R.drawable.ic_pencil_simple, stringResource(R.string.files_rename), onClick = onRename) else null,
            if (change) SheetAction(R.drawable.ic_folder, stringResource(R.string.files_move)) { actions.onMove(listOf(path)) } else null,
            if (change) SheetAction(R.drawable.ic_trash, stringResource(R.string.files_to_trash), danger = true, onClick = onTrash) else null,
        ),
        onDismiss,
    )
}

@Composable
private fun NameSheet(title: String, start: String, button: String, folder: FilePath, onDone: (String) -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf(start) }
    val trimmed = name.trim()
    val valid = runCatching { folder.child(trimmed) }.isSuccess
    FloatingSheet(onDismiss) { close ->
        SheetTitle(title)
        val submit = {
            if (valid) close {
                onDismiss()
                onDone(trimmed)
            }
        }
        InputField(
            name, { name = it }, stringResource(R.string.files_name), KeyboardType.Text, submit,
            error = if (trimmed.isEmpty() || valid) null else stringResource(R.string.files_name_invalid), container = Raid.colors.soft,
        )
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            PillButton(button, submit, icon = R.drawable.ic_check, enabled = valid)
            QuietButton(stringResource(R.string.cancel), { close(onDismiss) })
        }
    }
}

@Composable
private fun TrashScreen(state: FilesUiState, actions: FilesActions, modifier: Modifier) {
    var chosen by remember { mutableStateOf<TrashEntry?>(null) }
    var deleting by remember { mutableStateOf<List<TrashEntry>?>(null) }
    val trash = state.trash
    Box(modifier.fillMaxSize()) {
        ScreenList {
            block("header") { SubpageHeader(stringResource(R.string.files_trash), actions.onBack) }
            block("note") { Muted(stringResource(R.string.files_trash_note)) }
            if (state.failure != null) block("failure") {
                MessageCard(R.drawable.ic_warning, null, fileFailureText(state.failure)) {
                    PillButton(stringResource(R.string.retry), actions.onRetry, icon = R.drawable.ic_arrow_clockwise)
                }
            } else if (trash == null) block("loading") { LoadingCard() }
            else if (trash.isEmpty()) block("empty") { MessageCard(R.drawable.ic_trash, null, stringResource(R.string.files_trash_empty)) }
            if (!trash.isNullOrEmpty()) block("clear") {
                SoftButton(
                    stringResource(R.string.files_empty_trash), { deleting = trash }, Modifier.fillMaxWidth(), R.drawable.ic_trash,
                    container = Raid.colors.card, content = Raid.colors.bad, enabled = !state.busy,
                )
            }
            itemsIndexed(trash.orEmpty(), key = { _, entry -> "${entry.share}/${entry.id}" }) { _, entry ->
                Box(Modifier.gutter()) {
                    IconRow(
                        shownName(entry.name),
                        listOfNotNull(
                            stringResource(R.string.files_from, (entry.from ?: FilePath(listOf(entry.share))).parts.joinToString("/") { shownName(it) }),
                            entry.sizeBytes?.let { bytesText(it) }, entry.deletedAt?.let { dateTimeText(it) },
                        ).joinToString(", "),
                        Modifier.clip(RoundedCornerShape(20.dp)).clickable(!state.busy, role = Role.Button) { chosen = entry },
                        leading = { IconDisc(if (entry.kind == FileEntry.Kind.FOLDER) R.drawable.ic_folder else R.drawable.ic_file) },
                        trailing = { RaidIcon(R.drawable.ic_dots_three, tint = Raid.colors.muted) },
                    )
                }
            }
        }
        if (state.busy) CircularProgressIndicator(Modifier.align(Alignment.Center).size(52.dp), Orange, 4.dp, Raid.colors.soft)
    }
    chosen?.let { entry ->
        ActionSheet(
            shownName(entry.name),
            listOf(
                SheetAction(R.drawable.ic_arrow_clockwise, stringResource(R.string.files_restore)) { actions.onRestore(entry) },
                SheetAction(R.drawable.ic_trash, stringResource(R.string.files_delete_forever), danger = true) { deleting = listOf(entry) },
            ),
            { chosen = null },
        )
    }
    deleting?.let { entries ->
        ConfirmSheet(
            if (entries.size == 1) stringResource(R.string.files_delete_forever_title, shownName(entries.single().name)) else stringResource(R.string.files_empty_trash_title),
            (if (entries.size == 1) "" else pluralStringResource(R.plurals.files_items, entries.size, entries.size) + ". ") + stringResource(R.string.files_delete_forever_text),
            stringResource(R.string.files_delete_forever), { deleting = null; actions.onDeleteForever(entries) }, { deleting = null }, R.drawable.ic_trash, danger = true,
        )
    }
}

@Composable
private fun PreviewScreen(preview: FilePreview, actions: FilesActions, modifier: Modifier) {
    val content = preview.content
    if (!preview.isImage || content == null) return ScreenList(modifier) {
        block("header") { SubpageHeader(shownName(preview.path.name), actions.onBack) }
        if (content == null) block("loading") { LoadingCard() }
        else {
            if (preview.isCut) block("cut") { Muted(stringResource(R.string.files_cut)) }
            // In Stücken: Ein einziger riesiger Text ließe sich nicht flüssig scrollen.
            itemsIndexed(content.toString(Charsets.UTF_8).lines().chunked(40)) { _, lines ->
                SelectionContainer(Modifier.gutter()) {
                    Text(lines.joinToString("\n") { it.take(2_000) }, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
    val image by produceState<Result<Bitmap>?>(null, content) { value = withContext(Dispatchers.Default) { runCatching { decode(content) } } }
    val bitmap = image?.getOrNull()
    if (bitmap == null) return ScreenList(modifier) {
        block("header") { SubpageHeader(shownName(preview.path.name), actions.onBack) }
        block("state") { if (image == null) LoadingCard() else MessageCard(R.drawable.ic_image, null, stringResource(R.string.files_no_preview)) }
    }
    var scale by remember { mutableFloatStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    Box(modifier.fillMaxSize().background(Ink)) {
        Image(
            bitmap.asImageBitmap(), shownName(preview.path.name),
            Modifier.fillMaxSize().pointerInput(Unit) {
                detectTransformGestures { _, pan, zoom, _ ->
                    scale = (scale * zoom).coerceIn(1f, 8f)
                    val limit = Offset(size.width * (scale - 1) / 2, size.height * (scale - 1) / 2)
                    offset = (offset + pan).let { Offset(it.x.coerceIn(-limit.x, limit.x), it.y.coerceIn(-limit.y, limit.y)) }
                }
            }.graphicsLayer(scaleX = scale, scaleY = scale, translationX = offset.x, translationY = offset.y),
            contentScale = ContentScale.Fit,
        )
        RoundButton(
            R.drawable.ic_arrow_left, stringResource(R.string.back), actions.onBack, Modifier.windowInsetsPadding(WindowInsets.safeDrawing).padding(16.dp),
        )
    }
}

private const val MAX_SIDE = 2048

/** Verkleinert schon beim Lesen, sonst bräuchte ein großes Foto Hunderte Megabyte. */
private fun decode(content: ByteArray): Bitmap {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) return ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(content))) { decoder, info, _ ->
        val side = maxOf(info.size.width, info.size.height)
        if (side > MAX_SIDE) decoder.setTargetSize((info.size.width.toLong() * MAX_SIDE / side).toInt().coerceAtLeast(1), (info.size.height.toLong() * MAX_SIDE / side).toInt().coerceAtLeast(1))
        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
    }
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(content, 0, content.size, options)
    options.inSampleSize = generateSequence(1) { it * 2 }.first { maxOf(options.outWidth, options.outHeight) / it <= MAX_SIDE }
    options.inJustDecodeBounds = false
    return BitmapFactory.decodeByteArray(content, 0, content.size, options) ?: error("no image")
}
