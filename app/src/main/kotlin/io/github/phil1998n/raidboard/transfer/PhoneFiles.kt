// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.transfer

import android.app.Activity
import android.content.ClipData
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.core.content.FileProvider
import androidx.core.content.IntentCompat
import androidx.core.net.toUri
import io.github.phil1998n.raidboard.MainActivity
import io.github.phil1998n.raidboard.R
import io.github.phil1998n.raidboard.RaidboardApplication
import io.github.phil1998n.raidboard.domain.FilePath
import io.github.phil1998n.raidboard.inAppLanguage
import java.io.File
import java.util.UUID

/** Nur, was eine andere App über ihren eigenen Anbieter herausgibt. Ein file:-Pfad könnte auf Raidboards eigene Dateien zeigen. */
internal fun isForeignContent(uri: Uri, ownPackage: String) = uri.scheme == ContentResolver.SCHEME_CONTENT && uri.authority.let { authority ->
    // „0@paket“ meint denselben Anbieter für ein bestimmtes Android-Profil.
    val name = authority?.substringAfterLast('@')
    !name.isNullOrEmpty() && name != ownPackage && !name.startsWith("$ownPackage.")
}

/**
 * Ziel für „Teilen“. MainActivity nimmt von außen bewusst nichts an, deshalb prüft diese Activity, was ankommt, und
 * hinterlegt es in der App. Wohin es geht, entscheidet immer erst jemand hinter der App-Sperre.
 */
open class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val files = sharedFiles(intent).filter { isForeignContent(it, packageName) }.distinct().take(MOST)
        if (files.isEmpty() || !passOn(files)) Toast.makeText(this, inAppLanguage().getString(R.string.share_nothing), Toast.LENGTH_LONG).show()
        finish()
    }

    /** Das Leserecht gilt nur für diese Activity und muss weitergereicht werden. Ohne eigenes Recht lehnt Android das ab. */
    private fun passOn(files: List<Uri>): Boolean {
        try {
            startActivity(
                Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    .apply { clipData = clip(files) },
            )
        } catch (_: SecurityException) {
            return false
        }
        (applicationContext as RaidboardApplication).container.uploadLater(files)
        return true
    }

    companion object {
        private const val MOST = 500

        internal fun sharedFiles(intent: Intent): List<Uri> = runCatching {
            when (intent.action) {
                Intent.ACTION_SEND -> listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
                Intent.ACTION_SEND_MULTIPLE -> IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty().filterNotNull()
                else -> emptyList()
            }
        }.getOrDefault(emptyList())
    }
}

internal fun clip(files: List<Uri>): ClipData = ClipData(null, arrayOf("*/*"), ClipData.Item(files.first())).apply { files.drop(1).forEach { addItem(ClipData.Item(it)) } }

/** Beschreibt eine Datei auf dem Handy. Der Name kommt aus einer fremden App und wird deshalb bereinigt. */
fun ContentResolver.uploadSource(uri: Uri, fallbackName: String): UploadSource {
    var name: String? = null
    var size: Long? = null
    runCatching {
        query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                name = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME).takeIf { it >= 0 }?.let(cursor::getString)
                size = cursor.getColumnIndex(OpenableColumns.SIZE).takeIf { it >= 0 && !cursor.isNull(it) }?.let(cursor::getLong)?.takeIf { it >= 0 }
            }
        }
    }
    return UploadSource(FilePath.cleanName(name, fallbackName), size, uri.toString()) { openInputStream(uri) }
}

fun mimeType(name: String): String =
    MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream"

private const val READ_WRITE = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION

/**
 * Das Recht an einem gewählten Ziel endet sonst mit der Seite, die es gewählt hat. Wer die App schließt, bekäme die
 * übrigen Dateien nicht mehr. Nicht jede App bietet das dauerhafte Recht an, dann hält es nur der laufende Auftrag.
 */
private fun ContentResolver.keep(target: Uri) {
    runCatching { takePersistableUriPermission(target, READ_WRITE) }
}

/** Gibt alle Ziele zurück, die keine Übertragung mehr braucht, auch die eines abgebrochenen letzten Laufs. */
fun ContentResolver.releaseTargetsExcept(active: Set<String>) {
    persistedUriPermissions.filter { it.uri.toString() !in active }.forEach { runCatching { releasePersistableUriPermission(it.uri, READ_WRITE) } }
}

/** Legt [file] in einem gewählten Ordner des Handys an, sobald sie an der Reihe ist. */
fun ContentResolver.downloadInto(tree: Uri, file: FilePath, sizeBytes: Long?): DownloadItem {
    keep(tree)
    var created: Uri? = null
    return DownloadItem(file, sizeBytes, tree.toString(), { created?.let { DocumentsContract.deleteDocument(this, it) } }) {
        val folder = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        DocumentsContract.createDocument(this, folder, mimeType(file.name), file.name)?.also { created = it }?.let { openOutputStream(it, "wt") }
    }
}

fun ContentResolver.downloadTo(target: Uri, file: FilePath, sizeBytes: Long?): DownloadItem {
    keep(target)
    return DownloadItem(file, sizeBytes, target.toString(), { DocumentsContract.deleteDocument(this, target) }) { openOutputStream(target, "wt") }
}

/** Kopien zum Öffnen und Teilen. Sie liegen nur im Zwischenspeicher und verschwinden mit dem nächsten Start der App. */
object SharedCopies {
    private const val SPARE = 50L * 1024 * 1024
    private fun folder(context: Context) = File(context.cacheDir, "files")

    fun clear(context: Context) {
        folder(context).deleteRecursively()
    }

    fun hasSpaceFor(context: Context, sizeBytes: Long?) = context.cacheDir.usableSpace > (sizeBytes ?: 0) + SPARE

    fun file(context: Context, name: String) = File(File(folder(context), UUID.randomUUID().toString()), FilePath.cleanName(name, "file"))

    fun download(copy: File, file: FilePath, sizeBytes: Long?) = DownloadItem(file, sizeBytes, null, { copy.parentFile?.deleteRecursively() }) {
        copy.parentFile?.mkdirs()
        copy.outputStream()
    }

    /** Die andere App darf genau diese eine Datei lesen. */
    fun intent(context: Context, copy: File, share: Boolean): Intent {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", copy)
        val type = mimeType(copy.name)
        val intent = if (share) Intent(Intent.ACTION_SEND).setType(type).putExtra(Intent.EXTRA_STREAM, uri) else Intent(Intent.ACTION_VIEW).setDataAndType(uri, type)
        intent.clipData = clip(listOf(uri))
        return Intent.createChooser(intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), null).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
}

internal fun Transfer.grants(): ClipData? = uris.map(String::toUri).takeIf { it.isNotEmpty() }?.let(::clip)
/** Beim Hochladen genügt Lesen. Herunterladen legt Dateien an und räumt halbe wieder weg. */
internal val Transfer.grantFlags: Int get() = if (upload) Intent.FLAG_GRANT_READ_URI_PERMISSION else READ_WRITE
