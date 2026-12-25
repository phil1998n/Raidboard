// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.ssh

import io.github.phil1998n.raidboard.domain.FileEntry
import io.github.phil1998n.raidboard.domain.FileFailure
import io.github.phil1998n.raidboard.domain.FilePath
import io.github.phil1998n.raidboard.domain.FileSession
import io.github.phil1998n.raidboard.domain.TrashEntry
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.security.SecureRandom
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext

/**
 * Dateien über dieselbe root-Verbindung wie das Terminal. Jede Aktion ist ein eigener Shell-Aufruf mit festen
 * Funktionen, Namen gehen nur in einfachen Anführungszeichen hinein. Vor jeder Aktion wechselt die Shell in den Ordner
 * und prüft dessen wirklichen Ort, danach arbeitet sie nur noch relativ dazu. So kann auch eine untergeschobene
 * Verknüpfung nicht aus der Freigabe herausführen.
 */
class SshFiles(private val connection: SshConnection, private val root: String = "/mnt/user") : FileSession {
    override suspend fun list(folder: FilePath): List<FileEntry> {
        val records = text(if (folder.isRoot) call("shares") else call("list", folder)).split('\u0000').filter(String::isNotEmpty)
        return records.mapNotNull(::entry).filterNot { folder.isShare && it.name == FilePath.TRASH }
    }

    private fun entry(record: String): FileEntry? {
        val fields = record.split('\t', limit = 5)
        if (fields.size < 5) return null
        val kind = kind(fields[1])
        return FileEntry(
            fields[4], kind, fields[2].toLongOrNull().takeIf { kind == FileEntry.Kind.FILE && fields[0] != "l" },
            fields[3].substringBefore('.').toLongOrNull()?.let(::instant), isLink = fields[0] == "l",
        )
    }

    private fun kind(type: String) = when (type) {
        "d" -> FileEntry.Kind.FOLDER
        "f" -> FileEntry.Kind.FILE
        else -> FileEntry.Kind.OTHER
    }

    private fun instant(seconds: Long) = runCatching { Instant.ofEpochSecond(seconds) }.getOrNull()

    override suspend fun createFolder(folder: FilePath, name: String) {
        folder.child(name).requireChangeable()
        text(call("folder", folder, name))
    }

    override suspend fun move(from: FilePath, to: FilePath) {
        from.requireChangeable()
        to.requireChangeable()
        if (to.isInside(from)) throw FileFailure.Exists()
        text(call("move", from.parent, from.name, to.parent.share!!, to.parent.inShare, to.name))
    }

    override suspend fun moveToTrash(path: FilePath) {
        path.requireChangeable()
        text(call("trash", path.parent, path.name, random(), path.inShare))
    }

    override suspend fun trash(): List<TrashEntry> {
        // Je Eintrag vier Felder: Freigabe und Nummer, Name, Art und Größe, Herkunft.
        return text(call("trashed")).split('\u0000').chunked(5).filter { it.size == 5 }.map { (share, id, facts, name, origin) ->
            val from = runCatching { FilePath(listOf(share) + origin.split('/')) }.getOrNull()?.takeIf { it.name == name && !it.isShare }?.parent
            val kind = kind(facts.substringBefore('\t'))
            TrashEntry(
                share, id, name, kind, facts.substringAfter('\t').toLongOrNull().takeIf { kind == FileEntry.Kind.FILE }, from,
                id.substringBefore('-').toLongOrNull()?.let(::instant),
            )
        }.filter { TRASH_ID.matches(it.id) }
    }

    override suspend fun restore(entry: TrashEntry): FilePath {
        val folder = entry.from ?: FilePath(listOf(entry.share))
        folder.child(entry.name).requireChangeable()
        // Von oben nach unten: Der Ordner von damals kann inzwischen fehlen.
        for (depth in 2..folder.parts.size) FilePath(folder.parts.take(depth)).let {
            try {
                createFolder(it.parent, it.name)
            } catch (_: FileFailure.Exists) {
                // Der Normalfall.
            }
        }
        return withFreeName(entry.name) { name ->
            text(call("restore", folder, name, entry.checkedId(), entry.name))
            folder.child(name)
        }
    }

    override suspend fun deleteForever(entry: TrashEntry) {
        if (FilePath(listOf(entry.share)).isReadOnly) throw FileFailure.Protected()
        text(call("delete", FilePath(listOf(entry.share)), entry.checkedId()))
    }

    private fun TrashEntry.checkedId() = id.also { require(TRASH_ID.matches(it)) { "invalid id" } }

    override suspend fun readStart(file: FilePath, limit: Int): ByteArray {
        val target = LimitedOutput(limit)
        run(call("start", file.parent, file.name, limit.toString()), target)
        return target.content()
    }

    override suspend fun download(file: FilePath, target: OutputStream, onProgress: (Long, Long) -> Unit) {
        val output = SizedOutput(target, onProgress)
        run(call("read", file.parent, file.name), output)
        // Ein wachsendes Log darf länger sein, ein kürzeres Ergebnis ist unvollständig.
        if (output.expected.let { it == null || output.received < it }) throw FileFailure.Lost()
    }

    override suspend fun upload(folder: FilePath, name: String, source: InputStream, onProgress: (Long) -> Unit): String {
        folder.child(name).requireChangeable()
        val part = ".raidboard-${random()}.part"
        var sent = 0L
        try {
            run(call("receive", folder, part), ByteArrayOutputStream()) { target ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val count = try {
                        source.read(buffer)
                    } catch (e: java.io.IOException) {
                        throw SourceFailure(e)
                    }
                    if (count < 0) break
                    target.write(buffer, 0, count)
                    sent += count
                    onProgress(sent)
                }
            }
            return withFreeName(name) { free ->
                text(call("finish", folder, part, free, sent.toString()))
                free
            }
        } catch (e: Exception) {
            withContext(NonCancellable) { runCatching { text(call("discard", folder, part)) } }
            throw e
        }
    }

    private suspend fun <T> withFreeName(name: String, attempt: suspend (String) -> T): T {
        for (number in 1..MAX_NUMBER) try {
            return attempt(FilePath.numbered(name, number))
        } catch (_: FileFailure.Exists) {
            // Der nächste ist vielleicht frei.
        }
        throw FileFailure.Exists()
    }

    override suspend fun close() = connection.close()

    private fun FilePath.requireChangeable() {
        if (isRoot || isShare || isReadOnly) throw FileFailure.Protected()
    }

    private fun call(function: String, folder: FilePath? = null, vararg arguments: String): String {
        val place = folder?.let { listOf(it.share ?: throw FileFailure.Protected(), it.inShare) }.orEmpty()
        return "LC_ALL=C; export LC_ALL; ROOT=${quote(root)}; T=${FilePath.TRASH}\n$FUNCTIONS\nprintf '$MARK'\n" +
            (listOf("rb_$function") + (place + arguments).map(::quote)).joinToString(" ")
    }

    private suspend fun text(command: String) = ByteArrayOutputStream().also { run(command, it) }.toString("UTF-8")

    private suspend fun run(command: String, target: OutputStream, input: ((OutputStream) -> Unit)? = null) {
        val errors = ByteArrayOutputStream()
        val status = try {
            connection.run(command, AfterMark(target), LimitedOutput(4096, errors), input)
        } catch (e: java.io.IOException) {
            throw (e as? SourceFailure)?.cause ?: FileFailure.Lost()
        } catch (_: com.jcraft.jsch.JSchException) {
            throw FileFailure.Lost()
        }
        val message = errors.toString("UTF-8").trim()
        throw when (status) {
            0 -> return
            null -> FileFailure.Lost()
            NOT_FOUND -> FileFailure.NotFound()
            OUTSIDE -> FileFailure.Outside()
            EXISTS -> FileFailure.Exists()
            NOT_MOUNTED -> FileFailure.NotMounted()
            else -> if ("No space left" in message || "Disk quota" in message) FileFailure.NoSpace() else FileFailure.Other(message.lines().last())
        }
    }

    internal companion object {
        private const val NOT_FOUND = 3
        private const val OUTSIDE = 4
        private const val EXISTS = 5
        private const val NOT_MOUNTED = 8
        private const val MAX_NUMBER = 200
        private val TRASH_ID = Regex("[0-9]{1,12}-[0-9a-f]{16}")

        /** Vor der eigentlichen Ausgabe, falls das Profil des Servers beim Anmelden selbst etwas ausgibt. */
        private const val MARK = "\\001raidboard\\001"
        private val MARK_BYTES = "\u0001raidboard\u0001".toByteArray()

        private fun random() = ByteArray(8).also(SecureRandom()::nextBytes).joinToString("") { "%02x".format(it) }

        fun quote(text: String) = "'" + text.replace("'", "'\\''") + "'"

        private val FUNCTIONS = $$"""
            rb_base() { # Freigabe: ermittelt in B ihren wirklichen Ort, bei exklusiven Freigaben ist das /mnt/<Pool>/<Name>
              [ -d "$ROOT" ] || exit $$NOT_MOUNTED
              B=$(cd -P -- "$ROOT/$1" 2>/dev/null && pwd -P) || exit $$NOT_FOUND
              [ "${B##*/}" = "$1" ] && [ "${B%/*/*}" = "${ROOT%/*}" ] || exit $$OUTSIDE
            }
            rb_enter() { # Freigabe, Ordner darin
              rb_base "$1"
              cd -P -- "$B/$2" 2>/dev/null || exit $$NOT_FOUND
              case "$(pwd -P)/" in "$B/$T/"*) exit $$OUTSIDE ;; "$B/"*) ;; *) exit $$OUTSIDE ;; esac
            }
            rb_there() { [ -e "$1" ] || [ -L "$1" ]; }
            rb_inherit() { # Besitzer und Rechte wie der Ordner, Dateien ohne Ausführen
              chown -h "$(stat -c %u:%g .)" "$1" 2>/dev/null
              m=$(stat -c %a .)
              if [ -d "$1" ]; then chmod "$(printf %o $((0$m & 0777)))" "$1"; else chmod "$(printf %o $((0$m & 0666)))" "$1"; fi
            }
            rb_mv() { # überschreibt nie und verschiebt nie versehentlich in einen gleichnamigen Ordner
              rb_there "$1" || exit $$NOT_FOUND
              rb_there "$2" && exit $$EXISTS
              mv -nT -- "$1" "$2" || return 1
              rb_there "$1" && exit $$EXISTS
              return 0
            }
            rb_shares() {
              [ -d "$ROOT" ] || exit $$NOT_MOUNTED
              cd -P -- "$ROOT" && find . -mindepth 1 -maxdepth 1 -xtype d -printf '%y\t%Y\t0\t%T@\t%f\0'
            }
            rb_list() { rb_enter "$1" "$2"; find . -mindepth 1 -maxdepth 1 -printf '%y\t%Y\t%s\t%T@\t%f\0'; }
            rb_folder() {
              rb_enter "$1" "$2"
              rb_there "./$3" && exit $$EXISTS
              mkdir -- "./$3" && rb_inherit "./$3"
            }
            rb_move() {
              rb_enter "$1" "$2"; exec 8<.
              rb_enter "$4" "$5"
              rb_mv "/proc/self/fd/8/$3" "./$6"
            }
            rb_bin() { # wechselt in den Papierkorb der Freigabe
              rb_base "$1"
              cd -P -- "$B" || exit $$NOT_FOUND
              [ -L "$T" ] && exit $$OUTSIDE
              if [ ! -d "$T" ]; then
                [ -n "$2" ] || exit $$NOT_FOUND
                mkdir -m 700 "$T" || exit 1
              fi
              cd -P -- "./$T" && [ "$(pwd -P)" = "$B/$T" ] || exit $$OUTSIDE
              # Sonst käme nach „New Permissions“ jeder an Gelöschtes.
              chown "$(id -u):$(id -g)" . && chmod 700 .
            }
            rb_trash() {
              rb_enter "$1" "$2"; exec 8<.
              rb_there "/proc/self/fd/8/$3" || exit $$NOT_FOUND
              rb_bin "$1" new
              d="$(date +%s)-$4"
              mkdir -m 700 "./$d" "./$d/files" && printf %s "$5" > "./$d/origin" && rb_mv "/proc/self/fd/8/$3" "./$d/files/$3" && return 0
              rm -f "./$d/origin"; rmdir "./$d/files" "./$d"; return 1
            }
            rb_trashed() {
              [ -d "$ROOT" ] || exit $$NOT_MOUNTED
              for s in "$ROOT"/*; do (
                n=${s##*/}
                rb_base "$n"; cd -P -- "$B" || exit
                [ -d "$T" ] && [ ! -L "$T" ] && cd -P -- "./$T" || exit
                for d in *; do
                  [ -d "$d" ] && [ ! -L "$d" ] && [ -d "$d/files" ] && [ ! -L "$d/files" ] || continue
                  f=$(find "./$d/files" -mindepth 1 -maxdepth 1 -printf '%y\t%s' -quit)
                  [ -n "$f" ] || continue
                  printf '%s\0%s\0%s\0' "$n" "$d" "$f"
                  find "./$d/files" -mindepth 1 -maxdepth 1 -printf '%f\0' -quit
                  [ -f "$d/origin" ] && [ ! -L "$d/origin" ] && head -c 4096 "$d/origin"
                  printf '\0'
                done
              ); done
              return 0
            }
            rb_item() { [ -d "./$1" ] && [ ! -L "./$1" ] || exit $$NOT_FOUND; }
            rb_restore() {
              rb_bin "$1"; rb_item "$4"; rb_item "$4/files"; exec 8<.
              rb_enter "$1" "$2"
              rb_mv "/proc/self/fd/8/$4/files/$5" "./$3" || return 1
              cd /proc/self/fd/8/ && rm -rf --one-file-system -- "./$4"
            }
            rb_delete() {
              rb_bin "$1"; rb_item "$3"
              rm -rf --one-file-system -- "./$3" && ! rb_there "./$3"
            }
            rb_file() { # ermittelt in F die Datei, auch hinter einer Verknüpfung innerhalb der Freigabe
              rb_enter "$1" "$2"
              F="./$3"
              rb_there "$F" || exit $$NOT_FOUND
              if [ -L "$F" ]; then
                F=$(readlink -f -- "$F") || exit $$NOT_FOUND
                case "$F" in "$B/$T/"*) exit $$OUTSIDE ;; "$B/"*) ;; *) exit $$OUTSIDE ;; esac
              fi
              [ -f "$F" ] || exit $$NOT_FOUND
            }
            rb_start() { rb_file "$@"; head -c "$4" -- "$F"; }
            rb_read() { rb_file "$@"; printf '%s\0' "$(stat -c %s -- "$F")" && cat -- "$F"; }
            rb_receive() { rb_enter "$1" "$2"; umask 077; set -C; cat > "./$3"; }
            rb_finish() { # Teil, Name, erwartete Größe
              rb_enter "$1" "$2"
              [ -f "./$3" ] && [ ! -L "./$3" ] && [ "$(stat -c %s "./$3")" = "$5" ] || return 1
              rb_there "./$4" && exit $$EXISTS
              rb_inherit "./$3" && rb_mv "./$3" "./$4"
            }
            rb_discard() { rb_enter "$1" "$2"; rm -f -- "./$3"; }
        """.trimIndent()

        /** Verwirft alles bis einschließlich der Marke. */
        private class AfterMark(private val target: OutputStream) : OutputStream() {
            private var matched = 0

            override fun write(byte: Int) = write(byteArrayOf(byte.toByte()), 0, 1)
            override fun write(bytes: ByteArray, offset: Int, length: Int) {
                var position = offset
                val end = offset + length
                while (matched < MARK_BYTES.size && position < end) {
                    val byte = bytes[position++]
                    matched = if (byte == MARK_BYTES[matched]) matched + 1 else if (byte == MARK_BYTES[0]) 1 else 0
                }
                if (position < end) target.write(bytes, position, end - position)
            }
        }
    }
}

/** Fehler der eigenen Quelle oder des Ziels, nicht der Verbindung. */
internal class SourceFailure(override val cause: java.io.IOException) : java.io.IOException(cause)

/** Behält nur den Anfang. */
private class LimitedOutput(private val limit: Int, private val target: ByteArrayOutputStream = ByteArrayOutputStream()) : OutputStream() {
    override fun write(byte: Int) = write(byteArrayOf(byte.toByte()), 0, 1)
    override fun write(bytes: ByteArray, offset: Int, length: Int) = target.write(bytes, offset, minOf(length, limit - target.size()))
    fun content(): ByteArray = target.toByteArray()
}

/** Vor dem Inhalt steht die Größe, mit einer Null abgeschlossen. */
private class SizedOutput(private val target: OutputStream, private val onProgress: (Long, Long) -> Unit) : OutputStream() {
    private val head = StringBuilder()
    var expected: Long? = null
        private set
    var received = 0L
        private set

    override fun write(byte: Int) = write(byteArrayOf(byte.toByte()), 0, 1)
    override fun write(bytes: ByteArray, offset: Int, length: Int) {
        var position = offset
        val end = offset + length
        while (expected == null && position < end) {
            val byte = bytes[position++].toInt()
            if (byte == 0) expected = head.toString().toLongOrNull() ?: 0 else head.append(byte.toChar())
        }
        val size = expected ?: return
        if (position < end) {
            try {
                target.write(bytes, position, end - position)
            } catch (e: java.io.IOException) {
                throw SourceFailure(e)
            }
            received += end - position
        }
        onProgress(received, size)
    }
}
