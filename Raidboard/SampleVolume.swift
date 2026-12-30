// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// A tree of plain data in RAM. There are no system paths, links or remote handles.
struct SampleVolume {
    struct Scope: Equatable {
        private let session: UUID

        init?(session: UUID, profile: DemoProfile, value: Overview) {
            guard profile == .tower, value.name == profile.name, value.state == "STARTED",
                  let shares = value.shares.items else { return nil }
            let matches = shares.filter { $0.id == "s3" || $0.name == "media" }
            guard matches.count == 1, matches.first?.id == "s3", matches.first?.rawName == "media" else { return nil }
            self.session = session
        }
    }

    struct Entry: Identifiable {
        let locationID = UUID()
        fileprivate(set) var id = UUID()
        let name: String
        let bytes: Data
        var copyName: String? = nil
        var isFolder = false
    }

    enum Failure: Error { case invalid, denied, conflict, inactive, changed, length, noSpace }

    private struct Job {
        let id = UUID()
        let source, target: String
        let revision: UUID
        let size: Int
        var staging = Data()
    }

    private let drive = UUID()
    private var generation = UUID()
    private let capacity: Int
    private var transfer: Transfer?
    private let owner: Scope
    private var entries: [Path: Entry] = [:]
    private var jobs: [Job] = []

    init(scope: Scope, entries: [Entry], capacity: Int = .max) throws {
        guard capacity >= 0 else { throw Failure.noSpace }
        self.capacity = capacity
        owner = scope
        try checkSpace(entries)
        for file in entries {
            guard Self.valid(file.name) else { throw Failure.invalid }
            guard self.entries[[file.name]] == nil else { throw Failure.conflict }
            self.entries[[file.name]] = file
        }
    }

    static func sample(scope: Scope) throws -> Self {
        var volume = try Self(scope: scope, entries: [
            Entry(name: "Notes.txt", bytes: Data(String(localized: "Sunrise at the lake. Pack a tripod and a spare battery.").utf8),
                  copyName: "Notes (2).txt"),
            Entry(name: "Playlist.txt", bytes: Data("01  Mountains\n02  Coast\n03  Lake".utf8),
                  copyName: "Playlist (2).txt")
        ])
        try volume.createFolder("Trips", in: [], scope: scope)
        try volume.createFolder("Lake", in: ["Trips"], scope: scope)
        volume.entries[["Trips", "Lake", "View.txt"]] = Entry(name: "View.txt", bytes: Data("06:30 · 35 mm · f/8".utf8))
        return volume
    }

    // Relative components on one drive. No path strings or external origins are accepted.
    typealias Path = [String]

    struct TrashItem: Identifiable {
        let id = UUID()
        let number: Int
        let original: Path
        let date = Date()
        let name: String
        let isFolder: Bool
        fileprivate let tree: [Path: Entry]

        var itemCount: Int { tree.count - 1 }
        var byteCount: Int { tree[original]?.bytes.count ?? 0 }
    }

    enum Change {
        case move(Path, UUID)
        case erase(UUID)
    }

    private var bin = [TrashItem]()
    private var nextNumber = 1
    private var pending: (token: UUID, change: Change)?

    private static func valid(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 255 &&
        !name.unicodeScalars.contains(where: { $0 == "/" || $0 == "\0" || $0 == "\u{fffd}" }) &&
        name.lowercased() != ".raidboard-trash"
    }

    private static func validPath(_ path: Path) -> Bool {
        path.count <= 64 && path.allSatisfy(valid)
    }

    // Swift strings may compare equal even if their bytes differ. Validate every stored component.
    private func resolve(_ path: Path) -> Entry? {
        guard !path.isEmpty, Self.validPath(path) else { return nil }
        var prefix = Path()
        for name in path {
            prefix.append(name)
            guard let item = entries[prefix], item.name.utf8.elementsEqual(name.utf8),
                  item.isFolder || prefix.count == path.count else { return nil }
        }
        return entries[path]
    }

    mutating func list(in path: Path = [], scope: Scope?) -> [Entry] {
        guard scope == owner else { cancelAll(); return [] }
        guard path.isEmpty || resolve(path)?.isFolder == true else { return [] }
        return entries.compactMap { key, item in
            key.count == path.count + 1 && key.starts(with: path) ? item : nil
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    mutating func entry(at path: Path, scope: Scope?) -> Entry? {
        guard scope == owner else { cancelAll(); return nil }
        return resolve(path)
    }

    mutating func read(_ name: String, scope: Scope?) -> Data? {
        guard let item = entry(at: [name], scope: scope), !item.isFolder else { return nil }
        return item.bytes
    }

    mutating func trash(scope: Scope?) -> [TrashItem] {
        guard scope == owner else { cancelAll(); return [] }
        return bin
    }

    private func occupied(_ path: Path) -> Bool {
        entries[path] != nil || jobs.contains { [$0.target] == path }
    }

    // Keep an open directory on screen but invalidate actions based on its old contents.
    private mutating func reviseAncestors(of path: Path) {
        var prefix = Path()
        for name in path.dropLast() {
            prefix.append(name)
            entries[prefix]?.id = UUID()
        }
    }

    mutating func createFolder(_ name: String, in parent: Path, scope: Scope?) throws {
        try authorize(scope)
        let path = parent + [name]
        guard Self.validPath(path), parent.isEmpty || resolve(parent)?.isFolder == true else { throw Failure.invalid }
        guard !occupied(path) else { throw Failure.conflict }
        entries[path] = Entry(name: name, bytes: Data(), isFolder: true)
        reviseAncestors(of: path)
        pending = nil
    }

    private func validate(_ change: Change) throws {
        switch change {
        case .move(let path, let revision):
            guard let item = resolve(path), item.id == revision else { throw Failure.changed }
            guard !jobs.contains(where: { [$0.source] == path || [$0.target] == path }) else { throw Failure.conflict }
        case .erase(let id):
            guard bin.contains(where: { $0.id == id }) else { throw Failure.changed }
        }
    }

    mutating func prepare(_ change: Change, scope: Scope?) throws -> UUID {
        try authorize(scope)
        pending = nil
        try validate(change)
        let token = UUID()
        pending = (token, change)
        return token
    }

    mutating func cancelChange(_ token: UUID) {
        if pending?.token == token { pending = nil }
    }

    mutating func confirm(_ token: UUID, scope: Scope?) throws {
        try authorize(scope)
        guard let request = pending, request.token == token else { throw Failure.inactive }
        pending = nil
        try validate(request.change)
        switch request.change {
        case .move(let path, _):
            guard let root = resolve(path) else { throw Failure.changed }
            let tree = entries.filter { $0.key.starts(with: path) }
            bin.insert(TrashItem(number: nextNumber, original: path, name: root.name, isFolder: root.isFolder, tree: tree), at: 0)
            nextNumber += 1
            for key in tree.keys { entries.removeValue(forKey: key) }
            reviseAncestors(of: path)
        case .erase(let id):
            bin.removeAll { $0.id == id }
        }
    }

    private static func numbered(_ name: String, _ index: Int) -> String {
        var stem = name
        var ending = ""
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            let suffix = name[name.index(after: dot)...]
            if (1...12).contains(suffix.utf16.count) {
                ending = String(name[dot...])
                stem = String(name[..<dot])
            }
        }
        let tail = " (\(index))" + ending
        while stem.utf8.count + tail.utf8.count > 255 { stem.removeLast() }
        return stem + tail
    }

    mutating func restore(_ id: UUID, scope: Scope?) throws -> Path {
        try authorize(scope)
        guard let index = bin.firstIndex(where: { $0.id == id }) else { throw Failure.changed }
        let item = bin[index]
        // Prepare the entire subtree and its missing parents before publishing any entry.
        var additions = [Path: Entry]()
        var parent = Path()
        for component in item.original.dropLast() {
            parent.append(component)
            if occupied(parent) {
                guard resolve(parent)?.isFolder == true else { throw Failure.conflict }
            } else {
                additions[parent] = Entry(name: component, bytes: Data(), isFolder: true)
            }
        }
        var name = item.name
        var number = 1
        while occupied(parent + [name]) {
            number += 1
            name = Self.numbered(item.name, number)
        }
        let root = parent + [name]
        for (old, value) in item.tree {
            let new = root + old.dropFirst(item.original.count)
            guard let leaf = new.last, Self.validPath(new), !occupied(new), additions[new] == nil else {
                throw Failure.conflict
            }
            additions[new] = Entry(name: leaf, bytes: value.bytes,
                                   copyName: leaf == value.name ? value.copyName : nil, isFolder: value.isFolder)
        }
        entries.merge(additions) { existing, _ in existing }
        reviseAncestors(of: root)
        bin.remove(at: index)
        pending = nil
        return root
    }

    // Represents another change to the synthetic directory while a copy is pending.
    mutating func observe(_ file: Entry, in parent: Path = [], scope: Scope?) throws {
        try authorize(scope)
        let path = parent + [file.name]
        guard Self.validPath(path), parent.isEmpty || resolve(parent)?.isFolder == true else { throw Failure.invalid }
        if let old = entries[path], old.isFolder || file.isFolder || !old.name.utf8.elementsEqual(file.name.utf8) {
            throw Failure.conflict
        }
        try checkSpace([file], replacing: path)
        // Even a reappearing, byte-identical file is a new observation, not the queued source.
        entries[path] = Entry(name: file.name, bytes: file.bytes, copyName: file.copyName, isFolder: file.isFolder)
        reviseAncestors(of: path)
        pending = nil
    }

    var stagedBytes: Int { jobs.first?.staging.count ?? 0 }

    private mutating func authorize(_ scope: Scope?) throws {
        guard scope == owner else {
            cancelAll()
            throw Failure.denied
        }
    }

    mutating func enqueue(_ source: String, to target: String, scope: Scope?, expected: Int? = nil, revision: UUID? = nil) throws -> UUID {
        try authorize(scope)
        guard transfer == nil else { throw Failure.conflict }
        guard Self.valid(target), let file = resolve([source]), !file.isFolder else { throw Failure.invalid }
        if let revision, revision != file.id { throw Failure.changed }
        guard !occupied([target]) else { throw Failure.conflict }
        if let expected, file.bytes.count != expected { throw Failure.length }
        let job = Job(source: source, target: target, revision: file.id, size: file.bytes.count)
        pending = nil
        jobs.append(job)
        return job.id
    }

    private mutating func activeSource(_ id: UUID, scope: Scope?) throws -> Entry {
        guard let job = jobs.first, job.id == id else { throw Failure.inactive }
        try authorize(scope)
        if Task.isCancelled { cancel(id); throw CancellationError() }
        guard let file = entries[[job.source]], file.id == job.revision else {
            cancel(id)
            throw Failure.changed
        }
        guard entries[[job.target]] == nil else {
            cancel(id)
            throw Failure.conflict
        }
        return file
    }

    mutating func advance(_ id: UUID, scope: Scope?, limit: Int) throws {
        let file = try activeSource(id, scope: scope)
        guard limit > 0 else { cancel(id); throw Failure.length }
        let chunk = file.bytes.dropFirst(stagedBytes).prefix(limit)
        jobs[0].staging.append(contentsOf: chunk)
    }

    mutating func finish(_ id: UUID, scope: Scope?) throws {
        let file = try activeSource(id, scope: scope)
        let job = jobs.removeFirst()
        guard job.staging.count == job.size, job.staging == file.bytes else { throw Failure.length }
        try checkSpace([file])
        try Task.checkCancellation()
        // All validation and publication happen synchronously, with no suspension point.
        pending = nil
        entries[[job.target]] = Entry(name: job.target, bytes: job.staging)
    }

    mutating func cancelAll() {
        generation = UUID()
        jobs.removeAll()
        pending = nil
        transfer = nil
    }

    mutating func cancel(_ id: UUID) {
        jobs.removeAll { $0.id == id }
        if transfer?.id == id { transfer = nil }
    }
}

// Move within one synthetic drive, or copy a snapshot to a different drive in the same demo.
extension SampleVolume {
    struct Folder: Hashable {
        let path: Path
        fileprivate let drive, location, generation: UUID
    }

    private struct Transfer {
        let id = UUID()
        let source: Path
        let revision: UUID
        let folder: Folder
        let target: Path
        let staged: [Path: Entry]
    }

    private func reference(_ path: Path) -> Folder? {
        if path.isEmpty { return Folder(path: [], drive: drive, location: drive, generation: generation) }
        guard let item = resolve(path), item.isFolder else { return nil }
        return Folder(path: path, drive: drive, location: item.locationID, generation: generation)
    }

    mutating func folder(_ path: Path, scope: Scope?) -> Folder? {
        guard scope == owner else { cancelAll(); return nil }
        return reference(path)
    }

    mutating func folders(scope: Scope?) -> [Folder] {
        guard scope == owner else { cancelAll(); return [] }
        let paths = entries.keys.filter { entries[$0]?.isFolder == true }
        return ([[]] + paths.sorted { $0.lexicographicallyPrecedes($1) }).compactMap(reference)
    }

    private func checkSpace(_ incoming: [Entry], replacing old: Path? = nil) throws {
        guard capacity != .max else { return }
        var available = capacity
        func count(_ item: Entry) throws {
            guard item.bytes.count <= available else { throw Failure.noSpace }
            available -= item.bytes.count
        }
        for (path, entry) in entries where path != old { try count(entry) }
        for item in bin {
            for entry in item.tree.values { try count(entry) }
        }
        for entry in incoming { try count(entry) }
    }

    private func checkTarget(_ folder: Folder, _ target: Path) throws {
        guard folder.drive == drive, reference(folder.path) == folder else { throw Failure.changed }
        guard Self.validPath(target) else { throw Failure.invalid }
        guard !occupied(target) else { throw Failure.conflict }
    }

    private func stage(_ source: Path, revision: UUID, to target: Path) throws -> [Path: Entry] {
        guard let item = resolve(source), item.id == revision else { throw Failure.changed }
        guard transfer == nil, jobs.isEmpty else { throw Failure.conflict }
        var additions: [Path: Entry] = [:]
        for (path, entry) in entries where path.starts(with: source) {
            let new = target + path.dropFirst(source.count)
            guard Self.validPath(new), let name = new.last else { throw Failure.invalid }
            let copy = new.count == 1 && name == entry.name ? entry.copyName : nil
            additions[new] = Entry(name: name, bytes: entry.bytes, copyName: copy, isFolder: entry.isFolder)
        }
        return additions
    }

    mutating func move(_ source: Path, revision: UUID, to folder: Folder, name: String, scope: Scope?) throws {
        try authorize(scope)
        let target = folder.path + [name]
        try checkTarget(folder, target)
        guard !folder.path.starts(with: source) else { throw Failure.invalid }
        let additions = try stage(source, revision: revision, to: target)
        try Task.checkCancellation()
        // The entire target root is absent. No suspension between validation and replacement.
        entries = entries.filter { !$0.key.starts(with: source) }
        for (path, entry) in additions { entries[path] = entry }
        reviseAncestors(of: source)
        reviseAncestors(of: target)
        pending = nil
    }

    mutating func startTransfer(_ source: Path, revision: UUID, to folder: Folder, name: String,
                                destination: Self, scope: Scope?) throws -> UUID {
        try authorize(scope)
        guard owner == destination.owner, drive != destination.drive else { throw Failure.denied }
        let target = folder.path + [name]
        try destination.checkTarget(folder, target)
        let additions = try stage(source, revision: revision, to: target)
        try destination.checkSpace(Array(additions.values))
        try Task.checkCancellation()
        let request = Transfer(source: source, revision: revision, folder: folder, target: target, staged: additions)
        pending = nil
        transfer = request
        return request.id
    }

    @discardableResult
    mutating func finishTransfer(_ id: UUID, into destination: inout Self, scope: Scope?) throws -> Path {
        guard let request = transfer, request.id == id else { throw Failure.inactive }
        try authorize(scope)
        transfer = nil
        try Task.checkCancellation()
        guard destination.owner == owner, destination.drive != drive else { throw Failure.denied }
        // Every change to a descendant renews its ancestors' revisions.
        guard resolve(request.source)?.id == request.revision else { throw Failure.changed }
        try destination.checkTarget(request.folder, request.target)
        try destination.checkSpace(Array(request.staged.values))
        try Task.checkCancellation()
        // Across drives the source stays visible, even after successful publication.
        for (path, entry) in request.staged { destination.entries[path] = entry }
        destination.reviseAncestors(of: request.target)
        destination.pending = nil
        return request.target
    }
}
