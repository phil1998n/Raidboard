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
import java.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Dateien über dieselbe root-Verbindung wie das Terminal. Jede Aktion ist ein eigener Shell-Aufruf mit festen
 * Funktionen, Namen gehen nur in einfachen Anführungszeichen hinein. Vor jeder Aktion wechselt die Shell in den Ordner
 * und prüft dessen wirklichen Ort, danach arbeitet sie nur noch relativ dazu. In einer Freigabe schreiben auch andere,
 * etwa Container. Kein Befehl darf deshalb einem Weg mit mehreren Teilen oder einer Verknüpfung am Ziel folgen, auch
 * dann nicht, wenn sie erst nach der Prüfung entsteht.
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

    override suspend fun move(from: FilePath, to: FilePath): Boolean {
        from.requireChangeable()
        to.requireChangeable()
        if (to.isInside(from)) throw FileFailure.Exists()
        return text(call("move", from.parent, from.name, to.parent.share!!, to.parent.inShare, to.name, random(), from.inShare)) == "copied"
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
            withContext(NonCancellable) { withTimeoutOrNull(DISCARD_MILLIS) { runCatching { text(call("discard", folder, part)) } } }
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
        val script = "LC_ALL=C; export LC_ALL; ROOT=${quote(root)}; T=${FilePath.TRASH}\n$FUNCTIONS\nprintf '$MARK'\n" +
            (listOf("rb_$function") + (place + arguments).map(::quote)).joinToString(" ")
        // Ausdrücklich bash, und für die Shell von root nur Buchstaben und Ziffern: fish etwa liest Anführungszeichen anders.
        return $$"""exec bash -c 'eval "$(printf %s "$1" | base64 -d)"' raidboard """ + Base64.getEncoder().encodeToString(script.toByteArray())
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
            OTHER_DRIVE -> FileFailure.OtherDrive()
            else -> when {
                "No space left" in message || "Disk quota" in message -> FileFailure.NoSpace()
                status == CHANGED -> FileFailure.Changed()
                status == IN_TRASH -> FileFailure.InTrash()
                else -> FileFailure.Other(message.lines().last())
            }
        }
    }

    internal companion object {
        private const val NOT_FOUND = 3
        private const val OUTSIDE = 4
        private const val EXISTS = 5
        private const val OTHER_DRIVE = 6
        private const val CHANGED = 7
        private const val NOT_MOUNTED = 8
        private const val IN_TRASH = 9
        private const val MAX_NUMBER = 200
        private const val DISCARD_MILLIS = 10_000L
        private val TRASH_ID = Regex("[0-9]{1,12}-[0-9a-f]{16}")

        /** Vor der eigentlichen Ausgabe, falls das Profil des Servers beim Anmelden selbst etwas ausgibt. */
        private const val MARK = "\\001raidboard\\001"
        private val MARK_BYTES = "\u0001raidboard\u0001".toByteArray()

        private fun random() = ByteArray(8).also(SecureRandom()::nextBytes).joinToString("") { "%02x".format(it) }

        fun quote(text: String) = "'" + text.replace("'", "'\\''") + "'"

        private val FUNCTIONS = $$"""
            rb_here() { W=$(readlink -n /proc/self/cwd; printf x); W=${W%x}; } # der wirkliche Ort laut Kernel, nicht laut Shell
            rb_base() { # Freigabe: ermittelt in B ihren wirklichen Ort, bei exklusiven Freigaben ist das /mnt/<Pool>/<Name>
              [ -d "$ROOT" ] || exit $$NOT_MOUNTED
              cd -P -- "$ROOT/$1" 2>/dev/null || exit $$NOT_FOUND
              rb_here; B=$W
              [ "${B##*/}" = "$1" ] && [ "${B%/*/*}" = "${ROOT%/*}" ] || exit $$OUTSIDE
            }
            rb_enter() { # Freigabe, Ordner darin
              rb_base "$1"
              cd -P -- "./$2" 2>/dev/null || exit $$NOT_FOUND
              rb_here
              case "$W/" in "$B/$T/"*) exit $$OUTSIDE ;; "$B/"*) ;; *) exit $$OUTSIDE ;; esac
            }
            rb_into() { # Unterordner des geprüften Ordners, in dem die Shell steht
              P=$W/$1
              cd -P -- "./$1" 2>/dev/null || exit $$NOT_FOUND
              rb_here; [ "$W" = "$P" ] || exit $$OUTSIDE
            }
            rb_there() { [ -e "$1" ] || [ -L "$1" ]; }
            # Rechte wie der Ordner. Über umask, weil chmod einer inzwischen untergeschobenen Verknüpfung folgen würde.
            rb_umask() { m=$(stat -c %a .); umask "$(printf %o $((0777 & ~0$m)))"; }
            rb_owner() { chown -h "$(stat -c %u:%g .)" "$1" 2>/dev/null; return 0; }
            rb_mv() { # von Ordner 8 hierher, nur durch Umbenennen. Überschreibt nie und verschiebt nie versehentlich in einen gleichnamigen Ordner
              rb_there "/proc/self/fd/8/$1" || exit $$NOT_FOUND
              rb_there "./$2" && exit $$EXISTS
              if ! e=$(mv --no-copy -nTv -- "/proc/self/fd/8/$1" "./$2" 2>&1); then
                rb_there "./$2" && exit $$EXISTS
                case "$e" in *"Invalid cross-device link"*) exit $$OTHER_DRIVE ;; esac
                printf '%s\n' "$e" >&2; return 1
              fi
              # Übergeht mv ein vergebenes Ziel, meldet es je nach Version keinen Fehler. Der alte Name taugt nicht als
              # Beleg: Dort kann schon wieder etwas Neues stehen.
              case "$e" in "renamed "*) return 0 ;; esac
              exit $$EXISTS
            }
            # Stand eines Eintrags aus Ordner 8 samt allem darin. Ändert ihn jemand, ändert sich die Summe.
            rb_state() { find "/proc/self/fd/8/$1" -printf '%P\0%y\0%s\0%T@\0%C@\0' | sha256sum; }
            rb_one() { # ein Eintrag aus Ordner 8 (wirklicher Ort S) hierher, mit Besitzer, Rechten und Zeit
              if [ -L "/proc/self/fd/8/$1" ] || [ -f "/proc/self/fd/8/$1" ]; then
                # „all“ nimmt erweiterte Attribute mit, wo das Ziel sie kann. Einzeln verlangt scheiterte es sonst.
                cp --update=none -dT --preserve=all -- "/proc/self/fd/8/$1" "./$2"; return
              fi
              [ -d "/proc/self/fd/8/$1" ] || { echo "special file: $1" >&2; return 1; }
              mkdir -m 700 -- "./$2" || return 1
              (
                exec 7<.; D=$W
                cd "/proc/self/fd/8/$1" || exit 1
                rb_here; [ "$W" = "$S/$1" ] || exit $$OUTSIDE
                exec 8<.; S=$W
                cd "/proc/self/fd/7/" || exit 1
                W=$D; rb_into "$2"
                set -o pipefail
                find /proc/self/fd/8/ -mindepth 1 -maxdepth 1 -printf '%f\0' |
                  while IFS= read -r -d '' n; do rb_one "$n" "$n" </dev/null || exit 1; done || exit 1
                chown --reference=/proc/self/fd/8/ . && chmod --reference=/proc/self/fd/8/ . && touch -r /proc/self/fd/8/ .
              )
            }
            rb_shares() {
              [ -d "$ROOT" ] || exit $$NOT_MOUNTED
              cd -P -- "$ROOT" && find . -mindepth 1 -maxdepth 1 -xtype d -printf '%y\t%Y\t0\t%T@\t%f\0'
            }
            rb_list() { rb_enter "$1" "$2"; find . -mindepth 1 -maxdepth 1 -printf '%y\t%Y\t%s\t%T@\t%f\0'; }
            rb_folder() {
              rb_enter "$1" "$2"
              rb_there "./$3" && exit $$EXISTS
              rb_umask; mkdir -- "./$3" && rb_owner "./$3"
            }
            rb_move() { # Freigabe, Ordner, Name, Zielfreigabe, Zielordner, neuer Name, Nummer im Papierkorb, Herkunft
              rb_enter "$1" "$2"; exec 8<.
              rb_enter "$4" "$5"
              ( rb_mv "$3" "$6" ); r=$?
              [ $r = $$OTHER_DRIVE ] || return $r
              # Auf ein anderes Laufwerk geht es nur mit einer Kopie. In den Ordner schreibt vielleicht gerade ein Container,
              # deshalb löscht Raidboard das Original nie, sondern benennt es in den Papierkorb seiner Freigabe um.
              S=$(readlink -n /proc/self/fd/8; printf x); S=${S%x}
              case "$W/" in "$S/$3/"*) return 1 ;; esac
              # Reißt die Verbindung ab, läuft es trotzdem zu Ende. Wird die Shell beendet, räumt sie noch auf.
              stop=; trap '' HUP PIPE; trap 'stop=1' TERM INT
              t=".raidboard-$7.part"; before=$(rb_state "$3"); now=$(date +%s)
              ( rb_one "$3" "$t" ); r=$?
              [ "$before" = "$(rb_state "$3")" ] || r=$$CHANGED
              [ -z "$stop" ] || r=1
              [ $r != 0 ] || ( rb_trash "$1" "$2" "$3" "$7" "$8" "$now" ) || r=$?
              exec 8<.
              if [ $r = 0 ]; then
                ( rb_mv "$t" "$6" ) && { printf copied; return; }; r=$?
                # Der Name ist inzwischen vergeben: Das Original kommt zurück, wenn dort nicht auch schon etwas Neues steht.
                ( rb_restore "$1" "$2" "$3" "$now-$7" "$3" ) || r=$$IN_TRASH
              fi
              rm -rf --one-file-system -- "./$t"; return $r
            }
            rb_bin() { # wechselt in den Papierkorb der Freigabe
              rb_base "$1"
              [ -L "$T" ] && exit $$OUTSIDE
              if [ ! -d "$T" ]; then
                [ -n "$2" ] || exit $$NOT_FOUND
                mkdir -m 700 "$T" || exit 1
              fi
              rb_into "$T"
              # Sonst käme nach „New Permissions“ jeder an Gelöschtes.
              chown "$(id -u):$(id -g)" . && chmod 700 .
            }
            rb_trash() {
              rb_enter "$1" "$2"; exec 8<.
              rb_there "/proc/self/fd/8/$3" || exit $$NOT_FOUND
              rb_bin "$1" new; exec 6<.
              d="${6:-$(date +%s)}-$4"
              mkdir -m 700 "./$d" || return 1
              rb_into "$d"; exec 5<.
              mkdir -m 700 ./files && printf %s "$5" | dd of=./origin conv=excl status=none || return 1
              rb_into files
              ( rb_mv "$3" "$3" ); r=$?
              [ $r = 0 ] && return 0
              cd /proc/self/fd/5/ && rmdir ./files 2>/dev/null && rm -f ./origin && cd /proc/self/fd/6/ && rmdir "./$d"
              return $r
            }
            rb_trashed() {
              [ -d "$ROOT" ] || exit $$NOT_MOUNTED
              for s in "$ROOT"/*; do (
                n=${s##*/}
                rb_base "$n"; [ -d "$T" ] && [ ! -L "$T" ] || exit
                rb_into "$T"
                for d in *; do (
                  [ -d "./$d/files" ] || exit
                  rb_into "$d"; o=
                  # Nullen trennen die Felder und dürfen nicht aus der Notiz kommen.
                  [ -f ./origin ] && o=$(dd if=./origin iflag=nofollow,nonblock bs=4096 count=1 status=none | tr -d '\0'; printf x)
                  rb_into files
                  f=$(find . -mindepth 1 -maxdepth 1 -printf '%y\t%s\n%f' -quit; printf x)
                  [ "$f" != x ] || exit
                  f=${f%x}
                  printf '%s\0%s\0%s\0%s\0%s\0' "$n" "$d" "${f%%$'\n'*}" "${f#*$'\n'}" "${o%x}"
                ); done
              ); done
              return 0
            }
            rb_restore() {
              rb_bin "$1"; exec 7<.
              rb_into "$4"; rb_into files; exec 8<.
              rb_enter "$1" "$2"
              rb_mv "$5" "$3" || return 1
              cd /proc/self/fd/7/ && rm -rf --one-file-system -- "./$4"
            }
            rb_delete() {
              rb_bin "$1"
              [ -d "./$3" ] && [ ! -L "./$3" ] || exit $$NOT_FOUND
              rm -rf --one-file-system -- "./$3" && ! rb_there "./$3"
            }
            rb_file() { # öffnet die Datei als 9, auch hinter einer Verknüpfung innerhalb der Freigabe. Geprüft wird, was wirklich offen ist
              rb_enter "$1" "$2"
              rb_there "./$3" || exit $$NOT_FOUND
              if [ -L "./$3" ]; then
                F=$(readlink -f -- "./$3") || exit $$NOT_FOUND
                case "$F" in "$B/$T/"*) exit $$OUTSIDE ;; "$B/"*) ;; *) exit $$OUTSIDE ;; esac
              fi
              [ -f "./$3" ] || exit $$NOT_FOUND
              exec 9<"./$3" || exit $$NOT_FOUND
              F=$(readlink /proc/self/fd/9)
              case "$F" in "$B/$T/"*) exit $$OUTSIDE ;; "$B/"*) ;; *) exit $$OUTSIDE ;; esac
              [ -f /proc/self/fd/9 ] || exit $$NOT_FOUND
            }
            rb_start() { rb_file "$@"; head -c "$4" <&9; }
            rb_read() { rb_file "$@"; printf '%s\0' "$(stat -L -c %s /proc/self/fd/9)" && cat <&9; }
            rb_receive() { rb_enter "$1" "$2"; rb_umask; dd of="./$3" conv=excl bs=64K status=none; }
            rb_finish() { # Teil, Name, erwartete Größe
              rb_enter "$1" "$2"; exec 8<.
              [ -f "./$3" ] && [ ! -L "./$3" ] && [ "$(stat -c %s "./$3")" = "$5" ] || return 1
              rb_there "./$4" && exit $$EXISTS
              rb_owner "./$3"; rb_mv "$3" "$4"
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
