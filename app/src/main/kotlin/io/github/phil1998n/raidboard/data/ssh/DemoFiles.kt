// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.ssh

import io.github.phil1998n.raidboard.domain.FileEntry
import io.github.phil1998n.raidboard.domain.FileFailure
import io.github.phil1998n.raidboard.domain.FilePath
import io.github.phil1998n.raidboard.domain.FileSession
import io.github.phil1998n.raidboard.domain.TrashEntry
import java.io.InputStream
import java.io.OutputStream
import java.time.Duration
import java.time.Instant

/** Dateien des Demo-Servers. Sie bestehen nur im Speicher, Änderungen verschwinden mit der App. */
class DemoFiles : FileSession {
    private class Node(val content: ByteArray?, val at: Instant, val children: MutableMap<String, Node>? = null, val shownSize: Long? = null)

    private val top = folder(
        400,
        "appdata" to folder(3, "nextcloud" to folder(3), "plex" to folder(5)),
        "backup" to folder(20, "photos-2026.tar" to file(20, "demo", 48_318_382_080)),
        "documents" to folder(
            2, "Manuals" to folder(90),
            "network.txt" to file(2, "Router      192.0.2.1\nDemo-Tower  192.0.2.10\nPrinter     192.0.2.20\n"),
            "todo.md" to file(1, "# Demo\n\n- Replace disk 3\n- Check the UPS battery\n"),
        ),
        "media" to folder(
            6, "Movies" to folder(40, "Demo Movie.mkv" to file(40, "demo", 8_410_632_192)), "Music" to folder(12), "Photos" to folder(6),
        ),
    )
    private val bin = mutableListOf<Pair<TrashEntry, Node>>()

    private fun ago(days: Long) = Instant.now().minus(Duration.ofDays(days))
    private fun folder(days: Long, vararg children: Pair<String, Node>) = Node(null, ago(days), mutableMapOf(*children))
    private fun file(days: Long, text: String, size: Long? = null) = Node(text.toByteArray(), ago(days), shownSize = size)

    private fun node(path: FilePath): Node = path.parts.fold(top) { node, name -> node.children?.get(name) ?: throw FileFailure.NotFound() }
    private fun children(path: FilePath) = node(path).children ?: throw FileFailure.NotFound()
    private fun content(path: FilePath) = node(path).content ?: throw FileFailure.NotFound()

    private fun entry(name: String, node: Node) = FileEntry(
        name, if (node.children != null) FileEntry.Kind.FOLDER else FileEntry.Kind.FILE, node.content?.let { node.shownSize ?: it.size.toLong() }, node.at,
    )

    @Synchronized private fun put(folder: FilePath, name: String, node: Node) {
        val children = children(folder)
        if (name in children) throw FileFailure.Exists()
        children[name] = node
    }

    private fun freeName(folder: FilePath, name: String) = generateSequence(1) { it + 1 }.map { FilePath.numbered(name, it) }.first { it !in children(folder) }

    override suspend fun list(folder: FilePath) = children(folder).map { (name, node) -> entry(name, node) }
    override suspend fun createFolder(folder: FilePath, name: String) = put(folder, name, folder(0))

    override suspend fun move(from: FilePath, to: FilePath): Boolean {
        put(to.parent, to.name, node(from))
        children(from.parent).remove(from.name)
        return false
    }

    override suspend fun moveToTrash(path: FilePath) {
        val node = node(path)
        val entry = entry(path.name, node)
        bin += TrashEntry(path.share!!, "demo-${bin.size}-${System.nanoTime()}", path.name, entry.kind, entry.sizeBytes, path.parent, Instant.now()) to node
        children(path.parent).remove(path.name)
    }

    override suspend fun trash() = bin.map { it.first }

    override suspend fun restore(entry: TrashEntry): FilePath {
        val node = bin.first { it.first == entry }.second
        val folder = entry.from?.takeIf { runCatching { children(it) }.isSuccess } ?: FilePath(listOf(entry.share))
        val name = freeName(folder, entry.name)
        put(folder, name, node)
        deleteForever(entry)
        return folder.child(name)
    }

    override suspend fun deleteForever(entry: TrashEntry) {
        bin.removeAll { it.first == entry }
    }

    override suspend fun readStart(file: FilePath, limit: Int) = content(file).let { it.copyOf(minOf(it.size, limit)) }

    override suspend fun download(file: FilePath, target: OutputStream, onProgress: (Long, Long) -> Unit) = target.write(content(file))

    /** Liest nichts ein: Der Demo-Server merkt sich nur den Namen. */
    override suspend fun upload(folder: FilePath, name: String, source: InputStream, onProgress: (Long) -> Unit): String =
        freeName(folder, name).also { put(folder, it, file(0, "demo")) }

    override suspend fun close() = Unit
}
