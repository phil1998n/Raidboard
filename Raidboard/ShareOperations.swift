// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation

/// A path is resolved from the share root for each command. No command
/// accepts a shell fragment, absolute path, remote URL or overwrite flag.
enum ShareJob: Sendable {
    case list(SharePath), download(SharePath)
    case createFolder(SharePath), upload(SharePath, Data)
    case copy(SharePath, SharePath), move(SharePath, SharePath)
    case trash(SharePath), bin(String), restore(TrashItem), deleteForever(TrashItem)
    case uploadFile(SharePath, URL, FileProgress), downloadFile(SharePath, URL, FileProgress)
}

struct TrashItem: Sendable, Equatable {
    let share, id, name: String
    var origin: [String] = []
    var isFolder = false
    var size: UInt64?
    var deleted: Date? {
        guard let value = id.split(separator: "-").first.flatMap({ Double($0) }) else { return nil }
        return Date(timeIntervalSince1970: value)
    }
}

enum ShareResult: Sendable, Equatable {
    case entries([ShareEntry]), items([TrashItem]), data(Data), saved(SharePath), trashed(TrashItem)
}

typealias FileProgress = @Sendable (Int64, Int64) -> Void

protocol ShareIO {
    func modified(_ path: String) throws -> Date?
    func remove(_ path: String, directory: Bool) throws
    func stream(_ path: String, receive: (Data) throws -> Void) throws
    func writeNew(_ path: String, next: () throws -> Data?) throws
    func discardPart(_ path: String)
    func info(_ path: String) throws -> (kind: ShareEntry.Kind, size: UInt64?)?
    func list(_ path: String) throws -> [String]
    func read(_ path: String, limit: Int) throws -> Data
    func create(_ path: String) throws
    func putNew(_ path: String, data: Data) throws
    func renameExclusive(_ source: String, _ destination: String) throws
}

extension ShareIO {
    func modified(_ path: String) throws -> Date? { nil }
    func remove(_ path: String, directory: Bool) throws { throw ShareFileError.protected }
    func stream(_ path: String, receive: (Data) throws -> Void) throws { throw ShareFileError.unreadable }
    func writeNew(_ path: String, next: () throws -> Data?) throws { throw ShareFileError.protected }
    func discardPart(_ path: String) {}
}

struct ShareOperations<IO: ShareIO> {
    let io: IO
    let current: () -> Bool
    private let limit = 25 * 1024 * 1024

    private func check() throws {
        try Task.checkCancellation()
        guard current() else { throw SSHFailure.blocked }
    }

    private func verify(_ path: SharePath, folder: Bool) throws {
        try path.validate(directory: folder) { try io.info($0)?.kind }
    }

    private func empty(_ path: SharePath, confirmed: Bool) throws {
        try path.changeable(confirmed: confirmed)
        try verify(path.parent, folder: true)
        guard try io.info(path.absolute) == nil else { throw ShareFileError.conflict }
        try check()
    }

    private func read(_ path: SharePath) throws -> Data {
        try verify(path, folder: false)
        guard let size = try io.info(path.absolute)?.size, size <= limit else { throw ShareFileError.tooLarge }
        let bytes = try io.read(path.absolute, limit: Int(size))
        guard bytes.count == size else { throw ShareFileError.changed }
        try check()
        return bytes
    }

    private func publish(_ bytes: Data, to path: SharePath, confirmed: Bool) throws -> ShareResult {
        guard bytes.count <= limit else { throw ShareFileError.tooLarge }
        try empty(path, confirmed: confirmed)
        let temporary = try path.parent.absolute + "/.raidboard-part-" + UUID().uuidString
        try io.putNew(temporary, data: bytes)
        var published = false
        defer { if !published { io.discardPart(temporary) } }
        try empty(path, confirmed: confirmed)
        guard let info = try io.info(temporary), info.kind == .file, info.size == UInt64(bytes.count) else {
            throw ShareFileError.changed
        }
        try check()
        try io.renameExclusive(temporary, path.absolute)
        published = true
        return .saved(path)
    }

    private func bin(_ share: String, create: Bool) throws -> String {
        let path = try SharePath([share])
        try verify(path, folder: true)
        let bin = path.absolute + "/.Raidboard-Trash"
        if create, try io.info(bin) == nil {
            try check()
            try io.create(bin)
        }
        guard try io.info(bin)?.kind == .directory else { throw ShareFileError.missing }
        return bin
    }

    private func itemDirectory(_ bin: String, _ id: String) throws -> String {
        guard id.wholeMatch(of: /[0-9]{1,12}-[0-9a-f]{16}/) != nil else { throw ShareFileError.invalid }
        let path = bin + "/" + id
        guard try io.info(path)?.kind == .directory, try io.info(path + "/files")?.kind == .directory else {
            throw ShareFileError.outside
        }
        return path
    }

    private func trash(_ path: SharePath, confirmed: Bool) throws -> ShareResult {
        try path.changeable(confirmed: confirmed)
        try verify(path.parent, folder: true)
        guard let entry = try io.info(path.absolute), entry.kind == .file || entry.kind == .directory else { throw ShareFileError.outside }
        let share = path.parts[0]
        let folder = try bin(share, create: true)
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        let id = "\(Int64(Date().timeIntervalSince1970))-" + suffix
        let box = folder + "/" + id
        try check()
        try io.create(box)
        try io.create(box + "/files")
        try io.putNew(box + "/origin", data: Data(path.parts.dropFirst().joined(separator: "/").utf8))
        try verify(path.parent, folder: true)
        _ = try itemDirectory(folder, id)
        try check()
        try io.renameExclusive(path.absolute, box + "/files/" + path.name)
        return .trashed(TrashItem(share: share, id: id, name: path.name, origin: Array(path.parts.dropLast()),
                                  isFolder: entry.kind == .directory, size: entry.size))
    }

    private func restore(_ item: TrashItem, confirmed: Bool) throws -> ShareResult {
        let box = try itemDirectory(bin(item.share, create: false), item.id)
        let note = box + "/origin"
        guard try io.info(note)?.kind == .file,
              let name = String(data: try io.read(note, limit: 4096), encoding: .utf8) else { throw ShareFileError.invalid }
        let path = try SharePath([item.share] + name.components(separatedBy: "/"))
        guard path.name.utf8.elementsEqual(item.name.utf8),
              try path.parent == SharePath(item.origin) else { throw ShareFileError.changed }
        try empty(path, confirmed: confirmed)
        let source = box + "/files/" + path.name
        guard let entry = try io.info(source), entry.kind == .file || entry.kind == .directory else { throw ShareFileError.outside }
        try check()
        try io.renameExclusive(source, path.absolute)
        try? clearBox(box)
        return .saved(path)
    }

    func run(_ job: ShareJob, confirmed: Bool = false) throws -> ShareResult {
        try check()
        switch job {
        case .list(let path):
            try verify(path, folder: true)
            var seen = Set<String>()
            var result = [ShareEntry]()
            for name in try io.list(path.absolute) {
                try check()
                guard let next = try? path.child(name), let entry = try io.info(next.absolute),
                      !path.parts.isEmpty || entry.kind == .directory else { continue }
                guard seen.insert(name).inserted else { throw ShareFileError.conflict }
                result.append(ShareEntry(path: next, kind: entry.kind, size: entry.size, modified: try io.modified(next.absolute)))
            }
            return .entries(result)
        case .download(let path): return .data(try read(path))
        case .createFolder(let path):
            try empty(path, confirmed: confirmed)
            try io.create(path.absolute)
            return .saved(path)
        case .upload(let path, let bytes): return try publish(bytes, to: path, confirmed: confirmed)
        case .copy(let path, let new): return try publish(read(path), to: new, confirmed: confirmed)
        case .move(let path, let new):
            try path.moving(to: new, confirmed: confirmed)
            try verify(path.parent, folder: true)
            guard let entry = try io.info(path.absolute), entry.kind == .file || entry.kind == .directory else { throw ShareFileError.outside }
            try empty(new, confirmed: confirmed)
            try io.renameExclusive(path.absolute, new.absolute)
            return .saved(new)
        case .trash(let path): return try trash(path, confirmed: confirmed)
        case .restore(let item): return try restore(item, confirmed: confirmed)
        case .deleteForever(let item): return try delete(item, confirmed: confirmed)
        case .uploadFile(let path, let url, let progress):
            return try upload(path, url, confirmed: confirmed, progress: progress)
        case .downloadFile(let path, let url, let progress):
            return try download(path, url, progress: progress)
        case .bin(let share):
            let folder: String
            do { folder = try bin(share, create: false) } catch ShareFileError.missing { return .items([]) }
            var entries = [TrashItem]()
            for id in try io.list(folder) {
                try check()
                guard id.wholeMatch(of: /[0-9]{1,12}-[0-9a-f]{16}/) != nil else { continue }
                let box = try itemDirectory(folder, id)
                if let item = try inspect(box, share: share, id: id) { entries.append(item) }
            }
            return .items(entries)
        }
    }
}

private extension ShareOperations {
    func inspect(_ box: String, share: String, id: String) throws -> TrashItem? {
        let names = try io.list(box + "/files")
        guard !names.isEmpty else { return nil }
        guard names.count == 1, let name = names.first, try io.info(box + "/origin")?.kind == .file,
              let relative = String(data: try io.read(box + "/origin", limit: 4096), encoding: .utf8) else {
            throw ShareFileError.invalid
        }
        let path = try SharePath([share] + relative.components(separatedBy: "/"))
        guard path.name.utf8.elementsEqual(name.utf8), let info = try io.info(box + "/files/" + name),
              info.kind == .file || info.kind == .directory else { throw ShareFileError.outside }
        return TrashItem(share: share, id: id, name: name, origin: Array(path.parts.dropLast()),
                         isFolder: info.kind == .directory, size: info.size)
    }

    func clearBox(_ box: String) throws {
        try check()
        guard try io.info(box)?.kind == .directory, try io.info(box + "/files")?.kind == .directory,
              try io.list(box + "/files").isEmpty, try io.info(box + "/origin")?.kind == .file else {
            throw ShareFileError.changed
        }
        try io.remove(box + "/files", directory: true)
        try io.remove(box + "/origin", directory: false)
        try io.remove(box, directory: true)
    }

    func delete(_ item: TrashItem, confirmed: Bool) throws -> ShareResult {
        let original = try SharePath(item.origin + [item.name])
        try original.changeable(confirmed: confirmed)
        guard item.share.utf8.elementsEqual((item.origin.first ?? "").utf8) else { throw ShareFileError.invalid }
        let box = try itemDirectory(bin(item.share, create: false), item.id)
        guard let actual = try inspect(box, share: item.share, id: item.id), actual == item,
              try SharePath(actual.origin + [actual.name]) == original,
              try Set(io.list(box)) == ["origin", "files"] else { throw ShareFileError.changed }
        // Validate the entire subtree before the first removal. Never traverse
        // links, special files, nested trash, or unrepresentable names.
        var order = [([String], ShareEntry.Kind)]()
        func collect(_ parts: [String]) throws {
            try check()
            _ = try SharePath(parts)
            let path = box + "/files/" + parts.joined(separator: "/")
            guard path.utf8.count < 4096, let kind = try io.info(path)?.kind,
                  kind == .file || kind == .directory else { throw ShareFileError.outside }
            if kind == .directory {
                for child in try io.list(path) { try collect(parts + [child]) }
            }
            guard order.count < 50_000 else { throw ShareFileError.tooLarge }
            order.append((parts, kind))
        }
        try collect([item.name])
        for (parts, kind) in order {
            try check()
            var path = try itemDirectory(bin(item.share, create: false), item.id) + "/files"
            for part in parts.dropLast() {
                path += "/" + part
                guard try io.info(path)?.kind == .directory else { throw ShareFileError.outside }
            }
            path += "/" + (parts.last ?? "")
            guard try io.info(path)?.kind == kind else { throw ShareFileError.changed }
            try check()
            try io.remove(path, directory: kind == .directory)
        }
        try clearBox(box)
        return .trashed(item)
    }

    func numbered(_ path: SharePath, _ number: Int) throws -> SharePath {
        if number == 1 { return path }
        var stem = path.name, suffix = ""
        if let dot = stem.lastIndex(of: "."), dot != stem.startIndex, (2...13).contains(stem[dot...].count) {
            suffix = String(stem[dot...])
            stem = String(stem[..<dot])
        }
        suffix = " (\(number))" + suffix
        while stem.utf8.count + suffix.utf8.count > 255 { stem.removeLast() }
        return try path.parent.child(stem + suffix)
    }

    func upload(_ path: SharePath, _ url: URL, confirmed: Bool, progress: FileProgress) throws -> ShareResult {
        try path.changeable(confirmed: confirmed)
        try verify(path.parent, folder: true)
        guard url.isFileURL else { throw ShareFileError.invalid }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let source = try url.resourceValues(forKeys: keys)
        guard source.isRegularFile == true, source.isSymbolicLink != true, let size = source.fileSize else {
            throw ShareFileError.folders
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let temporary = try path.parent.absolute + "/.raidboard-part-" + UUID().uuidString
        var sent: Int64 = 0
        progress(0, Int64(size))
        try io.writeNew(temporary) {
            try check()
            guard let block = try input.read(upToCount: 32768), !block.isEmpty else { return nil }
            sent += Int64(block.count)
            guard sent <= size else { throw ShareFileError.sizeMismatch }
            progress(sent, Int64(size))
            return block
        }
        var published = false
        defer { if !published { io.discardPart(temporary) } }
        try check()
        guard sent == size, let info = try io.info(temporary), info.kind == .file, info.size == UInt64(sent) else {
            throw ShareFileError.sizeMismatch
        }
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let after = try fresh.resourceValues(forKeys: keys)
        guard after.fileSize == source.fileSize, after.contentModificationDate == source.contentModificationDate else {
            throw ShareFileError.changed
        }
        try verify(path.parent, folder: true)
        for i in 1...10000 {
            try check()
            let candidate = try numbered(path, i)
            if try io.info(candidate.absolute) != nil { continue }
            do { try io.renameExclusive(temporary, candidate.absolute) }
            catch ShareFileError.conflict { continue }
            published = true
            return .saved(candidate)
        }
        throw ShareFileError.conflict
    }

    func download(_ path: SharePath, _ url: URL, progress: FileProgress) throws -> ShareResult {
        try verify(path, folder: false)
        guard let size = try io.info(path.absolute)?.size, let total = Int64(exactly: size),
              url.isFileURL, path.name.utf8.elementsEqual(url.lastPathComponent.utf8) else { throw ShareFileError.changed }
        let stamp = try io.modified(path.absolute)
        try Data().write(to: url, options: [.withoutOverwriting, .completeFileProtection])
        var done: Int64 = 0
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: url) } }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        progress(0, total)
        try io.stream(path.absolute) { block in
            try check()
            guard total - done >= block.count else { throw ShareFileError.sizeMismatch }
            try output.write(contentsOf: block)
            done += Int64(block.count)
            progress(done, total)
        }
        try output.synchronize()
        try check()
        guard done == total else { throw ShareFileError.sizeMismatch }
        try verify(path, folder: false)
        guard try io.info(path.absolute)?.size == size, try io.modified(path.absolute) == stamp else {
            throw ShareFileError.changed
        }
        complete = true
        return .saved(path)
    }
}
