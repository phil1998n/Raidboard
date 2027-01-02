// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard

import io.github.phil1998n.raidboard.data.ssh.SshClient
import io.github.phil1998n.raidboard.data.ssh.SshFiles
import io.github.phil1998n.raidboard.data.ssh.SshLogin
import io.github.phil1998n.raidboard.domain.FileEntry
import io.github.phil1998n.raidboard.domain.FileFailure
import io.github.phil1998n.raidboard.domain.FilePath
import io.github.phil1998n.raidboard.domain.SshFailure
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import kotlin.random.Random
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Führt die Shell-Befehle wirklich aus, in einem nachgebauten /mnt. */
class SshFilesTest {
    @get:Rule val folder = TemporaryFolder()
    private lateinit var ssh: FakeSsh
    private lateinit var files: SshFiles
    private lateinit var mnt: File
    private val media get() = File(mnt, "user/media")
    private val appdata get() = File(mnt, "cache/appdata")

    @Before fun start() = runBlocking {
        val base = folder.root.canonicalFile
        ssh = FakeSsh(File(base, "home").apply { mkdirs() })
        mnt = File(base, "mnt")
        media.mkdirs()
        // Exklusive Freigaben sind in Unraid Verknüpfungen direkt auf den Pool.
        appdata.mkdirs()
        Files.createSymbolicLink(File(mnt, "user/appdata").toPath(), appdata.toPath())
        File(mnt, "user/system").mkdirs()
        val known = runCatching { SshClient(listOf("127.0.0.1"), ssh.port, null).connect(SshLogin.Password("rootpass")) }
            .exceptionOrNull().let { (it as SshFailure.HostKeyUnknown).hostKey }
        files = SshFiles(SshClient(listOf("127.0.0.1"), ssh.port, known).connect(SshLogin.Password("rootpass")), File(mnt, "user").path)
    }

    @After fun stop() = runBlocking {
        files.close()
        ssh.close()
    }

    private fun path(text: String) = FilePath(text.split('/').filter(String::isNotEmpty))
    private fun run(block: suspend () -> Unit) = runBlocking { withTimeout(60_000) { block() } }

    private inline fun <reified T : Throwable> fails(crossinline block: suspend () -> Any?) {
        val error = runCatching { runBlocking { withTimeout(20_000) { block() } } }.exceptionOrNull()
        assertTrue("expected ${T::class.simpleName}, got $error", error is T)
    }

    private suspend fun upload(target: String, name: String, bytes: ByteArray) = files.upload(path(target), name, ByteArrayInputStream(bytes))
    private suspend fun download(file: String) = ByteArrayOutputStream().also { files.download(path(file), it) }.toByteArray()

    private val awkward = listOf("a b.txt", "it's; rm -rf ~.txt", "\$(touch pwned)", "`id`", "*", "?.txt", "back\\slash", "zwei\\\\striche", "\\';touch pwned;#", "-rf", "neue\nZeile", "tab\there", "Größe 日本 🎬.mkv", " ", "\"quote\"")

    @Test fun listsSharesAndFolders() = run {
        File(media, "Filme").mkdirs()
        File(media, "a.txt").writeText("hallo")
        File(mnt, "user/lose-datei").writeText("x")
        assertEquals(setOf("media", "appdata", "system"), files.list(FilePath()).map { it.name }.toSet())
        assertTrue(files.list(FilePath()).all { it.kind == FileEntry.Kind.FOLDER })
        val entries = files.list(path("media")).associateBy { it.name }
        assertEquals(FileEntry.Kind.FOLDER, entries["Filme"]!!.kind)
        assertEquals(5L, entries["a.txt"]!!.sizeBytes)
        assertNotNull(entries["a.txt"]!!.modifiedAt)
        fails<FileFailure.NotFound> { files.list(path("media/weg")) }
    }

    @Test fun treatsEveryNameAsAName() = run {
        awkward.forEach { name ->
            assertEquals(name, upload("media", name, name.toByteArray()))
            assertEquals(name, String(download2(name)))
        }
        assertEquals(awkward.toSet(), files.list(path("media")).map { it.name }.toSet())
        files.createFolder(path("media"), "it's * here")
        awkward.forEach { files.move(FilePath(listOf("media", it)), FilePath(listOf("media", "it's * here", it))) }
        assertEquals(awkward.toSet(), files.list(path("media/it's * here")).map { it.name }.toSet())
        awkward.forEach { files.moveToTrash(FilePath(listOf("media", "it's * here", it))) }
        assertEquals(awkward.toSet(), files.trash().map { it.name }.toSet())
        assertEquals(emptyList<FileEntry>(), files.list(path("media/it's * here")))
        files.trash().forEach { assertEquals(FilePath(listOf("media", "it's * here", it.name)), files.restore(it)) }
        assertEquals(awkward.toSet(), files.list(path("media/it's * here")).map { it.name }.toSet())
        assertEquals(emptyList<Any>(), files.trash())
        assertFalse(File(folder.root, "home/pwned").exists())
        // Die Shell von root darf auch fish sein. Dort beendet \' die Anführungszeichen, deshalb bekommt sie keine Namen zu sehen.
        val plain = Regex(Regex.escape("exec bash -c 'eval \"\$(printf %s \"\$1\" | base64 -d)\"' raidboard ") + "[A-Za-z0-9+/=]+")
        ssh.commandsSeen.forEach { assertTrue(it, plain.matches(it)) }
    }

    private suspend fun download2(name: String) = ByteArrayOutputStream().also { files.download(FilePath(listOf("media", name)), it) }.toByteArray()

    @Test fun transfersLargeFilesUnchanged() = run {
        val bytes = Random(1).nextBytes(12_345_678)
        var progress = 0L
        files.upload(path("media"), "gross.bin", ByteArrayInputStream(bytes)) { progress = it }
        assertEquals(bytes.size.toLong(), progress)
        assertArrayEquals(bytes, File(media, "gross.bin").readBytes())
        var total = 0L
        val target = ByteArrayOutputStream()
        files.download(path("media/gross.bin"), target) { _, size -> total = size }
        assertArrayEquals(bytes, target.toByteArray())
        assertEquals(bytes.size.toLong(), total)
        assertArrayEquals(bytes.copyOf(1000), files.readStart(path("media/gross.bin"), 1000))
        assertEquals("leer", upload("media", "leer", ByteArray(0)))
        assertEquals(0, download("media/leer").size)
    }

    @Test fun ignoresWhatTheProfilePrints() = run {
        // So käme eine Ausgabe aus .bashrc an: vor allem anderen.
        ssh.greeting = "Willkommen\u0000auf\tTower"
        File(media, "a.txt").writeText("hallo")
        assertEquals(listOf("a.txt"), files.list(path("media")).map { it.name })
        assertEquals("hallo", String(download("media/a.txt")))
    }

    @Test fun neverOverwrites() = run {
        File(media, "a.txt").writeText("alt")
        File(media, "b.txt").writeText("b")
        File(media, "ordner").mkdirs()
        assertEquals("a (2).txt", upload("media", "a.txt", "neu".toByteArray()))
        assertEquals("a (3).txt", upload("media", "a.txt", "neu".toByteArray()))
        fails<FileFailure.Exists> { files.move(path("media/b.txt"), path("media/a.txt")) }
        fails<FileFailure.Exists> { files.move(path("media/b.txt"), path("media/ordner")) }
        fails<FileFailure.Exists> { files.move(path("media/ordner"), path("media/ordner/tiefer")) }
        fails<FileFailure.Exists> { files.createFolder(path("media"), "a.txt") }
        assertEquals("alt", File(media, "a.txt").readText())
        assertEquals("b", File(media, "b.txt").readText())
        assertEquals(0, File(media, "ordner").list()!!.size)
        // Auch eine Verknüpfung ins Leere belegt den Namen.
        Files.createSymbolicLink(File(media, "link").toPath(), File(media, "fehlt").toPath())
        assertEquals("link (2)", upload("media", "link", "x".toByteArray()))
        assertFalse(File(media, "fehlt").exists())
    }

    @Test fun staysInsideTheShare() = run {
        val secret = File(mnt, "geheim").apply { mkdirs() }
        File(secret, "shadow").writeText("root")
        Files.createSymbolicLink(File(media, "raus").toPath(), secret.toPath())
        Files.createSymbolicLink(File(media, "datei").toPath(), File(secret, "shadow").toPath())
        Files.createSymbolicLink(File(mnt, "user/falsch").toPath(), secret.toPath())
        File(media, "drin").mkdirs()
        File(media, "drin/a").writeText("a")
        Files.createSymbolicLink(File(media, "innen").toPath(), File(media, "drin/a").toPath())
        assertTrue(files.list(path("media")).first { it.name == "raus" }.isLink)
        fails<FileFailure.Outside> { files.list(path("media/raus")) }
        fails<FileFailure.Outside> { files.list(path("falsch")) }
        fails<FileFailure.Outside> { download("media/datei") }
        fails<FileFailure.Outside> { files.readStart(path("media/datei"), 10) }
        fails<FileFailure.Outside> { upload("media/raus", "neu", "x".toByteArray()) }
        fails<FileFailure.Outside> { files.moveToTrash(path("media/raus/shadow")) }
        fails<FileFailure.Outside> { files.move(path("media/drin/a"), path("media/raus/a")) }
        assertEquals("a", String(download("media/innen")))
        // Gelöscht wird nur die Verknüpfung selbst.
        files.moveToTrash(path("media/raus"))
        files.trash().forEach { files.deleteForever(it) }
        assertEquals("root", File(secret, "shadow").readText())
        assertEquals(listOf("shadow"), secret.list()!!.toList())
    }

    @Test fun refusesATrashThatLeadsElsewhere() = run {
        val other = File(mnt, "anderswo").apply { mkdirs() }
        File(media, "a").writeText("a")
        Files.createSymbolicLink(File(media, FilePath.TRASH).toPath(), other.toPath())
        fails<FileFailure.Outside> { files.moveToTrash(path("media/a")) }
        assertEquals(emptyList<Any>(), files.trash())
        assertTrue(File(media, "a").exists())
        assertEquals(0, other.list()!!.size)
    }

    /** In der Freigabe schreibt noch jemand, der Ordner genau während einer Aktion gegen Verknüpfungen tauscht. */
    private suspend fun whileSomeoneSwaps(attack: () -> Boolean, action: suspend () -> Unit) {
        val stop = java.util.concurrent.atomic.AtomicBoolean()
        val attacker = kotlin.concurrent.thread { while (!stop.get() && !runCatching(attack).getOrDefault(false)) Thread.onSpinWait() }
        try {
            action()
        } catch (_: FileFailure) {
            // Abbrechen ist erlaubt, woanders etwas anlegen nicht.
        } finally {
            stop.set(true)
            attacker.join()
        }
    }

    private fun swap(file: File, target: File): Boolean {
        if (!file.renameTo(File(media, "weg-${System.nanoTime()}"))) return false
        Files.createSymbolicLink(file.toPath(), target.toPath())
        return true
    }

    @Test fun neverFollowsALinkThatAppearsDuringAnAction() = run {
        val outside = File(mnt, "anderswo").apply { mkdirs() }
        val note = File(mnt, "notiz").apply { writeText("alt") }
        Files.setPosixFilePermissions(note.toPath(), PosixFilePermissions.fromString("rw-------"))
        val trash = File(media, FilePath.TRASH)
        fun items() = trash.listFiles().orEmpty().filter { File(it, "origin").parentFile!!.isDirectory }
        repeat(12) { round ->
            File(media, "a$round").writeText("a")
            whileSomeoneSwaps({ items().any { swap(File(it, "files"), outside) } }) { files.moveToTrash(path("media/a$round")) }
            trash.deleteRecursively()
            File(media, "b$round").writeText("b")
            whileSomeoneSwaps({ items().any { Files.createSymbolicLink(File(it, "origin").toPath(), note.toPath()); true } }) { files.moveToTrash(path("media/b$round")) }
            trash.deleteRecursively()
            whileSomeoneSwaps({ swap(File(media, "neu$round"), note) }) { files.createFolder(path("media"), "neu$round") }
        }
        assertEquals(emptyList<String>(), outside.list()!!.toList())
        assertEquals("alt", note.readText())
        assertEquals("rw-------", PosixFilePermissions.toString(Files.getPosixFilePermissions(note.toPath())))
    }

    /** Ersetzt einen Befehl auf dem Server. „REAL“ steht darin für den echten. */
    private fun replace(command: String, script: String) {
        val bin = File(folder.root, "home/bin").apply { mkdirs() }
        ssh.prelude = "export PATH='$bin':\"\$PATH\""
        File(bin, command).run {
            writeText("#!/bin/bash\n${script.replace("REAL", "env PATH=\"\${PATH#*:}\" $command")}\n")
            assertTrue(setExecutable(true))
        }
    }

    /** Zwischen den Freigaben media und appdata geht Umbenennen wie zwischen zwei Laufwerken nicht. */
    private fun separateDrives(beforeTrashing: String = ":", afterTrashing: String = ":") = replace(
        "mv",
        """
        side() { case "${'$'}1/" in */appdata/*) echo 1 ;; *) echo 2 ;; esac; }
        from=${'$'}(readlink /proc/self/fd/8); here=${'$'}(readlink /proc/self/cwd)
        [ "${'$'}(side "${'$'}from")" = "${'$'}(side "${'$'}here")" ] || { echo 'mv: Invalid cross-device link' >&2; exit 1; }
        case "${'$'}here" in */${FilePath.TRASH}/*) $beforeTrashing ;; esac
        REAL "${'$'}@"; result=${'$'}?
        case "${'$'}here" in */${FilePath.TRASH}/*) $afterTrashing ;; esac
        exit ${'$'}result
        """.trimIndent(),
    )

    @Test fun movesFoldersToAnotherDrive() = run {
        // Umbenennen geht dorthin nicht, die App kopiert dann selbst.
        separateDrives()
        val old = File(media, "Alt/tief/neue\nZeile").apply { mkdirs() }
        awkward.forEach { File(old, it).writeText(it) }
        File(media, "Alt/leer").mkdirs()
        Files.createSymbolicLink(File(media, "Alt/link").toPath(), File("/etc/hostname").toPath())
        Files.setPosixFilePermissions(File(old, "*").toPath(), PosixFilePermissions.fromString("rw-r-----"))
        File(media, "Alt/tief").setLastModified(1_600_000_000_000)
        assertTrue(files.move(path("media/Alt"), path("appdata/Neu")))
        assertFalse(File(media, "Alt").exists())
        // Gelöscht wird nichts: Das Original liegt im Papierkorb seiner Freigabe und lässt sich zurückholen.
        val original = files.trash().single()
        assertEquals(path("media"), original.from)
        assertEquals(path("media/Alt"), files.restore(original))
        assertEquals("*", File(old, "*").readText())
        File(media, "Alt").deleteRecursively()
        assertEquals(listOf("Neu"), files.list(path("appdata")).map { it.name })
        val new = File(appdata, "Neu")
        assertEquals(setOf("tief", "leer", "link"), new.list()!!.toSet())
        assertTrue(Files.isSymbolicLink(File(new, "link").toPath()))
        awkward.forEach { assertEquals(it, File(new, "tief/neue\nZeile/$it").readText()) }
        assertEquals("rw-r-----", PosixFilePermissions.toString(Files.getPosixFilePermissions(File(new, "tief/neue\nZeile/*").toPath())))
        assertEquals(1_600_000_000_000, File(new, "tief").lastModified())
        files.move(path("appdata/Neu/tief/neue\nZeile/*"), path("media/stern"))
        files.trash().forEach { files.deleteForever(it) }
        assertFalse(files.move(path("media/stern"), path("media/stern2")))
        files.move(path("media/stern2"), path("media/stern"))
        assertEquals("*", File(media, "stern").readText())
        // Ohne vollständige Kopie bleibt das Alte stehen.
        replace("cp", "echo 'cp: No space left on device' >&2; exit 1")
        fails<FileFailure.NoSpace> { files.move(path("appdata/Neu"), path("media/voll")) }
        assertEquals(listOf("stern"), files.list(path("media")).map { it.name })
        assertEquals(emptyList<Any>(), files.trash())
        assertEquals("-rf", File(new, "tief/neue\nZeile/-rf").readText())
    }

    /** Ein Container schreibt weiter, während sein Ordner auf ein anderes Laufwerk geht. */
    @Test fun losesNothingThatIsWrittenWhileMoving() = run {
        val old = File(media, "App").apply { mkdirs() }
        fun all() = listOf(media, appdata).flatMap { it.walk() }.filter { it.isFile }
        fun reset() {
            old.mkdirs()
            File(old, "a").writeText("alt")
            File(old, "b").writeText("alt")
        }

        // Schon kopierte Datei geändert oder neue angelegt: Es bleibt alles, wie es war.
        for (change in listOf("echo neu >> '$old/a'", "echo neu > '$old/neu'", "rm -f '$old/a'")) {
            reset()
            separateDrives()
            replace("cp", "REAL \"\$@\"; r=\$?; $change; exit \$r")
            fails<FileFailure.Changed> { files.move(path("media/App"), path("appdata/App")) }
            assertEquals(emptyList<FileEntry>(), files.list(path("appdata")))
            assertEquals(emptyList<Any>(), files.trash())
            assertTrue(File(old, "b").exists())
            old.deleteRecursively()
        }
        File(folder.root, "home/bin/cp").delete()

        // Erst nach der letzten Prüfung geschrieben, auch in eine noch offene Datei: Es steht im Original im Papierkorb.
        reset()
        separateDrives("echo spaet > '$old/neu'; echo spaet >> '$old/a'")
        java.io.FileOutputStream(File(old, "b"), true).use { open ->
            assertTrue(files.move(path("media/App"), path("appdata/App")))
            open.write("offen".toByteArray())
        }
        assertEquals("alt", File(appdata, "App/a").readText())
        val kept = all().filter { FilePath.TRASH in it.path && it.parentFile!!.name == "App" }.associate { it.name to it.readText() }
        assertEquals(mapOf("a" to "altspaet\n", "b" to "altoffen", "neu" to "spaet\n"), kept)
    }

    @Test fun bringsTheOriginalBackIfTheNameIsTakenMeanwhile() = run {
        val old = File(media, "App").apply { mkdirs() }
        File(old, "a").writeText("alt")
        separateDrives("echo fremd > '$appdata/App'")
        fails<FileFailure.Exists> { files.move(path("media/App"), path("appdata/App")) }
        assertEquals("alt", File(old, "a").readText())
        assertEquals(emptyList<Any>(), files.trash())
        assertEquals(listOf("App"), appdata.list()!!.toList())
        assertEquals("fremd\n", File(appdata, "App").readText())

        // Auch der alte Name ist wieder vergeben: Dann sagt die App, wo das Original liegt.
        File(appdata, "App").delete()
        separateDrives("echo fremd > '$appdata/App'", afterTrashing = "echo neu > '$old'")
        fails<FileFailure.InTrash> { files.move(path("media/App"), path("appdata/App")) }
        assertEquals("neu\n", old.readText())
        assertEquals(listOf("App"), files.trash().map { it.name })
        assertEquals(listOf("App"), appdata.list()!!.toList())
    }

    @Test fun leavesNoHalfCopyWhenTheConnectionBreaks() = run {
        File(media, "App").mkdirs()
        File(media, "App/a").writeText("alt")
        separateDrives()
        val begun = File(folder.root, "begun")
        replace("cp", "touch '$begun'; sleep 1; REAL \"\$@\"")
        val moving = CoroutineScope(Dispatchers.IO).async { runCatching { files.move(path("media/App"), path("appdata/App")) } }
        while (!begun.exists()) delay(20)
        files.close()
        assertTrue(moving.await().isFailure)
        // Mal beendet der Server die Shell, mal läuft sie zu Ende. Halbe Kopien bleiben in keinem Fall liegen.
        fun halfway() = appdata.list()!!.any { it.startsWith(".raidboard-") } || File(media, "App").exists() == File(appdata, "App").exists()
        withTimeout(20_000) { while (halfway()) delay(100) }
        val kept = if (File(appdata, "App").exists()) appdata else media
        assertEquals("alt", File(kept, "App/a").readText())
    }

    @Test fun neverCopiesIntoTheTrash() = run {
        // Eine Freigabe kann selbst aus mehreren Laufwerken bestehen, etwa mit ZFS. Dann bleibt alles stehen.
        File(media, "a").writeText("a")
        replace("mv", "echo 'mv: Invalid cross-device link' >&2; exit 1")
        fails<FileFailure.OtherDrive> { files.moveToTrash(path("media/a")) }
        fails<FileFailure.OtherDrive> { files.move(path("media/a"), path("appdata/a")) }
        assertEquals("a", File(media, "a").readText())
        assertEquals(emptyList<FileEntry>(), files.list(path("appdata")))
        assertEquals(emptyList<String>(), File(media, FilePath.TRASH).list()!!.toList())
    }

    @Test fun survivesForeignThingsInTheTrash() = run {
        fun plant(id: String, name: String, origin: String) = File(media, "${FilePath.TRASH}/$id/files/$name").apply {
            parentFile!!.mkdirs()
            writeText("x")
            File(parentFile!!.parentFile, "origin").writeText(origin)
        }
        plant("1700000000-aaaaaaaaaaaaaaaa", "echt", "echt\u0000media\u00001600000000-bbbbbbbbbbbbbbbb\u0000f\t1\u0000erfunden\u0000erfunden")
        assertEquals(listOf("echt"), files.trash().map { it.name })
        files.trash().forEach { files.deleteForever(it) }
        plant("1700000000-cccccccccccccccc", FilePath.TRASH, FilePath.TRASH)
        fails<FileFailure.BadName> { files.restore(files.trash().single()) }
    }

    @Test fun keepsDeletedThingsUntilTheyAreRemoved() = run {
        File(media, "Filme/Alt").mkdirs()
        File(media, "Filme/Alt/film.mkv").writeText("film")
        File(appdata, "conf").writeText("c")
        files.moveToTrash(path("media/Filme/Alt"))
        files.moveToTrash(path("appdata/conf"))
        // Der Papierkorb gehört dem jeweiligen Speicherort und taucht in der Liste nicht auf.
        assertTrue(File(appdata, FilePath.TRASH).exists())
        assertFalse(files.list(path("media")).any { it.name == FilePath.TRASH })
        assertEquals("rwx------", PosixFilePermissions.toString(Files.getPosixFilePermissions(File(media, FilePath.TRASH).toPath())))
        val alt = files.trash().first { it.name == "Alt" }
        assertEquals(path("media/Filme"), alt.from)
        assertEquals(FileEntry.Kind.FOLDER, alt.kind)
        assertNotNull(alt.deletedAt)
        // Der alte Ordner ist weg und wird neu angelegt.
        File(media, "Filme").delete()
        assertEquals(path("media/Filme/Alt"), files.restore(alt))
        assertEquals("film", File(media, "Filme/Alt/film.mkv").readText())
        // Ist der Platz inzwischen belegt, bleibt beides erhalten.
        files.moveToTrash(path("media/Filme/Alt"))
        File(media, "Filme/Alt").mkdirs()
        assertEquals(path("media/Filme/Alt (2)"), files.restore(files.trash().first { it.name == "Alt" }))
        files.deleteForever(files.trash().single())
        assertEquals(emptyList<Any>(), files.trash())
        assertFalse(File(appdata, "conf").exists())
        fails<FileFailure.NotFound> { files.deleteForever(alt) }
    }

    @Test fun ignoresAForgedOrigin() = run {
        File(media, "a").writeText("a")
        files.moveToTrash(path("media/a"))
        val item = File(media, FilePath.TRASH).listFiles()!!.single()
        File(item, "origin").writeText("../../geheim/a")
        val entry = files.trash().single()
        assertNull(entry.from)
        assertEquals(path("media/a"), files.restore(entry))
    }

    @Test fun protectsSharesAndSystem() = run {
        File(mnt, "user/system/docker.img").writeText("x")
        fails<FileFailure.Protected> { files.moveToTrash(path("media")) }
        fails<FileFailure.Protected> { files.move(path("media"), path("media2")) }
        fails<FileFailure.Protected> { files.moveToTrash(path("system/docker.img")) }
        fails<FileFailure.Protected> { upload("system", "x", ByteArray(1)) }
        fails<FileFailure.Protected> { files.createFolder(path("system"), "x") }
        assertEquals("x", String(download("system/docker.img")))
        listOf("..", ".", "", "a/b", "a\u0000b", FilePath.TRASH).forEach { name ->
            assertTrue(name, runCatching { path("media").child(name) }.exceptionOrNull() is FileFailure.BadName)
        }
    }

    @Test fun inheritsOwnerAndRights() = run {
        val target = File(media, "geteilt").apply { mkdirs() }
        Files.setPosixFilePermissions(target.toPath(), PosixFilePermissions.fromString("rwxrwxrwx"))
        upload("media/geteilt", "a.txt", ByteArray(1))
        files.createFolder(path("media/geteilt"), "neu")
        fun rights(name: String) = PosixFilePermissions.toString(Files.getPosixFilePermissions(File(target, name).toPath()))
        assertEquals("rw-rw-rw-", rights("a.txt"))
        assertEquals("rwxrwxrwx", rights("neu"))
        assertEquals(Files.getOwner(target.toPath()), Files.getOwner(File(target, "a.txt").toPath()))
    }

    @Test fun movesBetweenShares() = run {
        File(media, "a").writeText("a")
        files.move(path("media/a"), path("appdata/b"))
        assertEquals("a", File(appdata, "b").readText())
        assertFalse(File(media, "a").exists())
        fails<FileFailure.NotFound> { files.move(path("media/a"), path("appdata/c")) }
    }

    @Test fun leavesNothingBehindAfterACancelledUpload() = run {
        // Mehrmals, denn ob gerade geschrieben oder gewartet wird, ist Zufall.
        repeat(20) {
            val started = CompletableDeferred<Unit>()
            val endless = object : InputStream() {
                override fun read() = 1
            }
            val job = kotlinx.coroutines.CoroutineScope(Dispatchers.Default).launch {
                files.upload(path("media"), "nie", endless) { if (it > 5_000_000) started.complete(Unit) }
            }
            started.await()
            withTimeout(10_000) { job.cancelAndJoin() }
        }
        assertEquals(emptyList<String>(), media.list()!!.toList())
        // Die Verbindung selbst überlebt den Abbruch.
        assertEquals("a", upload("media", "a", ByteArray(3)))
    }

    /** Das Netz ist weg, ohne dass die Verbindung endet: Schreiben blockiert, sobald der Puffer voll ist. */
    @Test fun cancelsWhileTheNetworkIsStuck() = run {
        ssh.setWindow(100_000_000)
        val stuck = java.util.concurrent.atomic.AtomicBoolean()
        java.net.ServerSocket(0).apply { receiveBufferSize = 8192 }.use { door ->
            kotlin.concurrent.thread(isDaemon = true) {
                runCatching {
                    while (true) {
                        val client = door.accept()
                        val server = java.net.Socket("127.0.0.1", ssh.port)
                        for ((from, to) in listOf(client to server, server to client)) kotlin.concurrent.thread(isDaemon = true) {
                            runCatching {
                                val buffer = ByteArray(8192)
                                while (true) {
                                    while (stuck.get()) Thread.sleep(20)
                                    val count = from.getInputStream().read(buffer)
                                    if (count < 0) break
                                    to.getOutputStream().write(buffer, 0, count)
                                }
                            }
                            runCatching { to.close() }
                        }
                    }
                }
            }
            val known = runCatching { SshClient(listOf("127.0.0.1"), door.localPort, null).connect(SshLogin.Password("rootpass")) }
                .exceptionOrNull().let { (it as SshFailure.HostKeyUnknown).hostKey }
            val slow = SshFiles(SshClient(listOf("127.0.0.1"), door.localPort, known).connect(SshLogin.Password("rootpass")), File(mnt, "user").path)
            val endless = object : InputStream() {
                override fun read() = 1
            }
            val job = kotlinx.coroutines.CoroutineScope(Dispatchers.Default).launch {
                slow.upload(path("media"), "nie", endless) { if (it > 1_000_000) stuck.set(true) }
            }
            while (!stuck.get()) kotlinx.coroutines.delay(10)
            kotlinx.coroutines.delay(1_000)
            withTimeout(20_000) {
                job.cancelAndJoin()
                slow.close()
            }
        }
    }

    @Test fun reportsAFailingSourceAsLocal() = run {
        val broken = object : InputStream() {
            var count = 0
            override fun read(): Int = if (count++ > 100_000) throw IOException("Quelle weg") else 1
        }
        fails<IOException> { files.upload(path("media"), "halb", broken) }
        assertEquals(emptyList<String>(), media.list()!!.toList())
    }

    @Test fun noticesAStoppedArray() = run {
        File(mnt, "user").renameTo(File(mnt, "weg"))
        fails<FileFailure.NotMounted> { files.list(FilePath()) }
        fails<FileFailure.NotMounted> { files.list(path("media")) }
        fails<FileFailure.NotMounted> { files.trash() }
    }

    @Test fun cleansNamesFromOtherApps() {
        assertEquals("b.jpg", FilePath.cleanName("../a/b.jpg", "Datei"))
        assertEquals("a_b_.txt", FilePath.cleanName("a:b?.txt", "Datei"))
        assertEquals("Datei", FilePath.cleanName("..", "Datei"))
        assertEquals("Datei", FilePath.cleanName(null, "Datei"))
        assertEquals("gpj.exe", FilePath.cleanName("\u202Egpj.exe", "Datei"))
        val long = FilePath.cleanName("ü".repeat(300) + ".jpeg", "Datei")
        assertTrue(long.endsWith(".jpeg") && long.toByteArray().size <= 255)
        assertTrue(FilePath.numbered(long, 12).let { it.endsWith(" (12).jpeg") && FilePath.isUsableName(it) })
        assertEquals("archiv (2)", FilePath.numbered("archiv", 2))
    }
}
