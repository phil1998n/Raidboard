// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.domain

import java.io.InputStream
import java.io.OutputStream
import java.time.Instant

/**
 * Ort innerhalb der Benutzerfreigaben. Ohne Teile ist es die Liste der Freigaben, der erste Teil ist die Freigabe.
 * Namen kommen auch vom Server, deshalb ist ein unmöglicher ein [FileFailure] und kein Programmierfehler.
 */
data class FilePath(val parts: List<String> = emptyList()) {
    init {
        if (!parts.all(::isUsableName) || parts.getOrNull(1) == TRASH) throw FileFailure.BadName()
    }

    val share: String? get() = parts.firstOrNull()
    val name: String get() = parts.lastOrNull().orEmpty()
    val isRoot: Boolean get() = parts.isEmpty()
    /** Eine Freigabe selbst wird unter „Freigaben“ verwaltet, nicht als Ordner. */
    val isShare: Boolean get() = parts.size == 1
    val parent: FilePath get() = FilePath(parts.dropLast(1))
    /** Der Weg innerhalb der Freigabe. */
    val inShare: String get() = parts.drop(1).joinToString("/")

    fun child(name: String) = FilePath(parts + name)
    fun isInside(other: FilePath) = parts.size >= other.parts.size && parts.subList(0, other.parts.size) == other.parts

    /** Hier legt Unraid Docker und VMs ab. Ein falscher Griff legt sie lahm. */
    val isReadOnly: Boolean get() = share == "system"
    val needsCare: Boolean get() = share == "appdata" || share == "domains"

    companion object {
        /** Liegt in jeder Freigabe, aus der etwas gelöscht wurde. */
        const val TRASH = ".Raidboard-Trash"
        private const val MAX_BYTES = 255

        /** Was Linux als einzelnen Namen annimmt. Ein Ersatzzeichen heißt, dass der echte Name nicht darstellbar ist. */
        fun isUsableName(name: String) = name.isNotEmpty() && name != "." && name != ".." && '/' !in name && '\u0000' !in name &&
            '\uFFFD' !in name && name.toByteArray().size <= MAX_BYTES

        /** Macht aus dem Namen, den eine andere App nennt, einen, der auch unter Windows lesbar bleibt. */
        fun cleanName(name: String?, fallback: String): String {
            val cleaned = name.orEmpty().substringAfterLast('/').substringAfterLast('\\')
                .filterNot { it.isISOControl() || it in '\u202A'..'\u202E' || it in '\u2066'..'\u2069' }
                .map { if (it in "<>:\"|?*\uFFFD") '_' else it }.joinToString("").trim().trimEnd('.', ' ').trimStart('.')
            return shorten(cleaned.ifEmpty { fallback }, "")
        }

        /** „Bild.jpg“ wird zu „Bild (2).jpg“. */
        fun numbered(name: String, number: Int): String = if (number < 2) name else shorten(name, " ($number)")

        /** Kürzt vor der Endung, bis der Name mit [addition] passt. */
        private fun shorten(name: String, addition: String): String {
            val ending = name.substringAfterLast('.', "").let { if (it.isEmpty() || it.length > 12 || name.startsWith(".") && name.count { c -> c == '.' } == 1) "" else ".$it" }
            var stem = name.removeSuffix(ending)
            while ((stem + addition + ending).toByteArray().size > MAX_BYTES) stem = stem.dropLast(if (stem.last().isLowSurrogate()) 2 else 1)
            return stem + addition + ending
        }
    }
}

data class FileEntry(
    val name: String,
    val kind: Kind,
    /** Nur bei Dateien. */
    val sizeBytes: Long? = null,
    val modifiedAt: Instant? = null,
    /** Zeigt auf etwas anderes. [kind] beschreibt dann das Ziel. */
    val isLink: Boolean = false,
) {
    enum class Kind { FOLDER, FILE, OTHER }

    /** Sonst lässt sich der Eintrag nur ansehen, weil sein Name nicht eindeutig zurückgeschickt werden kann. */
    val isUsable: Boolean get() = FilePath.isUsableName(name)
}

data class TrashEntry(
    val share: String,
    val id: String,
    val name: String,
    val kind: FileEntry.Kind,
    val sizeBytes: Long?,
    /** Ordner, aus dem er kam. `null`, wenn die Notiz dazu fehlt oder nicht stimmt. */
    val from: FilePath?,
    val deletedAt: Instant?,
)

/** Offene Verbindung zu den Dateien eines Servers. Funktionen werfen bei Fehlern [FileFailure]. */
interface FileSession {
    suspend fun list(folder: FilePath): List<FileEntry>
    suspend fun createFolder(folder: FilePath, name: String)

    /**
     * Verschiebt oder benennt um, überschreibt aber nie etwas. Auf ein anderes Laufwerk wird kopiert, das Original liegt
     * danach im Papierkorb. Nur dann ist das Ergebnis `true`.
     */
    suspend fun move(from: FilePath, to: FilePath): Boolean
    suspend fun moveToTrash(path: FilePath)
    suspend fun trash(): List<TrashEntry>

    /** Legt fehlende Ordner wieder an und liefert den Ort, an dem der Eintrag jetzt steht. */
    suspend fun restore(entry: TrashEntry): FilePath
    suspend fun deleteForever(entry: TrashEntry)

    /** Liest höchstens [limit] Bytes vom Anfang der Datei. */
    suspend fun readStart(file: FilePath, limit: Int): ByteArray

    /** [onProgress] nennt übertragene Bytes und Gesamtgröße. */
    suspend fun download(file: FilePath, target: OutputStream, onProgress: (Long, Long) -> Unit = { _, _ -> })

    /** Erscheint erst vollständig unter dem endgültigen Namen. Ist er vergeben, zählt er weiter. Liefert den Namen. */
    suspend fun upload(folder: FilePath, name: String, source: InputStream, onProgress: (Long) -> Unit = {}): String
    suspend fun close()
}

sealed class FileFailure(message: String? = null) : Exception(message) {
    class NotFound : FileFailure()
    /** Der Name ist vergeben. */
    class Exists : FileFailure()
    /** Der Weg führt über eine Verknüpfung aus der Freigabe heraus. */
    class Outside : FileFailure()
    /** Das Array ist gestoppt. */
    class NotMounted : FileFailure()
    class NoSpace : FileFailure()
    /** Der Papierkorb liegt auf einem anderen Laufwerk, Umbenennen geht dorthin nicht. */
    class OtherDrive : FileFailure()
    /** Während des Kopierens hat jemand das Original geändert. */
    class Changed : FileFailure()
    /** Das Verschieben ist gescheitert, und das Original ließ sich nicht aus dem Papierkorb zurückholen. */
    class InTrash : FileFailure()
    class Protected : FileFailure()
    /** Der Name ist an dieser Stelle nicht möglich. */
    class BadName : FileFailure()
    /** Verbindung abgerissen. */
    class Lost : FileFailure()
    class Other(val detail: String) : FileFailure(detail)
}
