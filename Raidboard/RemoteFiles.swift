// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Observation
import os

private extension TrashItem {
    var row: TrashRow {
        TrashRow(id: id, share: share, name: name, origin: origin, isFolder: isFolder,
                 size: size.flatMap(Int64.init(exactly:)), deleted: deleted)
    }
}

@MainActor @Observable
final class RemoteFiles: RootConnection, FilesModel {
    private(set) var folder = [String]()
    private(set) var entries: [FileRow]?
    private(set) var problem: FileProblem?
    private(set) var busy = false
    private(set) var transfer: FileTransfer?
    private(set) var notice: FileNotice?
    private(set) var trash: [TrashRow]?
    @ObservationIgnored private var listing: Task<Void, Never>?
    @ObservationIgnored private var binning: Task<Void, Never>?
    @ObservationIgnored private var editing: Task<Void, Never>?
    @ObservationIgnored private var copying: Task<[URL]?, Never>?
    @ObservationIgnored private var temporary = [URL]()
    @ObservationIgnored private var batch = UUID()
    @ObservationIgnored private var binItems = [TrashItem]()

    var access: FileAccess {
        switch folder.first {
        case nil, "system": .readOnly
        case "appdata", "domains": .care
        default: .change
        }
    }

    override func cleanUp() {
        listing?.cancel()
        binning?.cancel()
        editing?.cancel()
        copying?.cancel()
        copying = nil
        batch = UUID()
        for directory in temporary { try? FileManager.default.removeItem(at: directory) }
        temporary.removeAll()
        binItems.removeAll()
        folder = []
        trash = nil
        entries = nil
        busy = false
        transfer = nil
        dismissNotice()
    }

    func dismissNotice() {
        notice = nil
        problem = nil
    }

    private func report(_ error: Error) {
        if ToolEnvironment.viewOnly { problem = .viewOnly; return }
        if let failure = error as? ShareFileError {
            switch failure {
            case .conflict: problem = .exists
            case .invalid: problem = .badName
            case .missing: problem = folder.isEmpty ? .notMounted : .notFound
            case .outside: problem = .outside
            case .protected: problem = .protected
            case .changed, .tooLarge: problem = .changed
            case .unreadable: problem = .lost
            case .folders: problem = .folders
            case .sizeMismatch: problem = .sizeMismatch
            case .noSpace: problem = .noSpace
            }
        } else if (error as? CocoaError)?.code == .fileWriteOutOfSpace { problem = .phoneFull }
        else { problem = .lost }
    }

    private func execute(_ job: ShareJob) async throws -> ShareResult {
        try Task.checkCancellation()
        guard lease.valid, !ToolEnvironment.viewOnly, let channel else { throw SSHFailure.blocked }
        let result = try await channel.files(job, confirmed: true)
        try Task.checkCancellation()
        return result
    }

    func open(_ folder: [String]) {
        guard stage == .open else { return }
        self.folder = folder
        entries = nil
        dismissNotice()
        reload()
    }

    func reload() {
        guard stage == .open else { return }
        listing?.cancel()
        listing = Task { [weak self, folder] in
            guard let self else { return }
            do {
                guard case .entries(let rows) = try await execute(.list(SharePath(folder))) else { throw ShareFileError.changed }
                entries = rows.map {
                    FileRow(name: $0.path.name, kind: $0.kind == .directory ? .folder : ($0.kind == .file ? .file : .link),
                            size: $0.size.flatMap(Int64.init(exactly:)), modified: $0.modified,
                            usable: $0.kind == .directory || $0.kind == .file)
                }
            } catch { if !Task.isCancelled { report(error) } }
        }
    }

    func openTrash() {
        guard stage == .open else { return }
        binning?.cancel()
        trash = nil
        binItems = []
        binning = Task { [weak self] in
            guard let self else { return }
            do {
                guard case .entries(let shares) = try await execute(.list(SharePath())) else { throw ShareFileError.unreadable }
                var found = [TrashItem]()
                for share in shares where share.kind == .directory && share.path.name != "system" {
                    guard case .items(let items) = try await execute(.bin(share.path.name)) else { throw ShareFileError.changed }
                    found += items
                }
                binItems = found.sorted { ($0.deleted ?? .distantPast) > ($1.deleted ?? .distantPast) }
                trash = binItems.map(\.row)
            } catch { if !Task.isCancelled { report(error) } }
        }
    }

    private func change(_ notice: FileNotice, bin: Bool = false, jobs: () throws -> [ShareJob]) {
        guard stage == .open, !busy else { return }
        dismissNotice()
        guard !ToolEnvironment.viewOnly else { problem = .viewOnly; return }
        guard bin || access != .readOnly else { problem = .protected; return }
        do {
            let operations = try jobs()
            guard !operations.isEmpty else { return }
            busy = true
            editing = Task { [weak self] in
                guard let self else { return }
                do {
                    for job in operations { _ = try await execute(job) }
                    self.notice = notice
                } catch { if !Task.isCancelled { report(error) } }
                guard !Task.isCancelled else { return }
                busy = false
                reload()
                if bin { openTrash() }
            }
        } catch { report(error) }
    }

    private func path(_ row: FileRow, in folder: [String]) throws -> SharePath {
        guard row.usable, row.kind != .link else { throw ShareFileError.outside }
        return try SharePath(folder + [row.name])
    }

    func createFolder(_ name: String) {
        change(.done) { [.createFolder(try SharePath(folder + [name]))] }
    }

    func rename(_ row: FileRow, to name: String) {
        change(.done) { [.move(try path(row, in: folder), try SharePath(folder + [name]))] }
    }

    func move(_ rows: [FileRow], from source: [String]) {
        change(.moved(rows.count)) {
            try rows.map { .move(try path($0, in: source), try path($0, in: folder)) }
        }
    }

    func moveToTrash(_ rows: [FileRow]) {
        change(.trashed(rows.count)) { try rows.map { .trash(try path($0, in: folder)) } }
    }

    private func item(_ row: TrashRow) throws -> TrashItem {
        guard let item = binItems.first(where: { $0.row == row }) else { throw ShareFileError.changed }
        return item
    }

    func restore(_ row: TrashRow) {
        change(.restored(row.origin.joined(separator: "/")), bin: true) { [.restore(try item(row))] }
    }

    func deleteForever(_ rows: [TrashRow]) {
        change(.done, bin: true) { try rows.map { .deleteForever(try item($0)) } }
    }

    func upload(_ files: [URL]) {
        _ = start(files, rows: [])
    }

    func download(_ rows: [FileRow]) async -> [URL]? {
        guard let task = start([], rows: rows) else { return nil }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    func cancelTransfer() { copying?.cancel() }

    private func start(_ files: [URL], rows: [FileRow]) -> Task<[URL]?, Never>? {
        let upload = !files.isEmpty
        let count = upload ? files.count : rows.count
        guard count > 0, stage == .open, !busy else { return nil }
        dismissNotice()
        guard !ToolEnvironment.viewOnly else { problem = .viewOnly; return nil }
        guard !upload || access != .readOnly else { problem = .protected; return nil }
        guard rows.allSatisfy({ $0.kind == .file && $0.usable }) else { problem = .folders; return nil }
        busy = true
        let id = UUID()
        batch = id
        let task = Task<[URL]?, Never> { [weak self, folder] in
            guard let self else { return nil }
            var urls = [URL]()
            var directories = [URL]()
            var success = false
            defer {
                if !success { for directory in directories { try? FileManager.default.removeItem(at: directory) } }
                if batch == id {
                    batch = UUID()
                    transfer = nil
                    copying = nil
                    busy = false
                    if upload { reload() }
                }
            }
            do {
                for i in 0..<count {
                    try Task.checkCancellation()
                    let path = try upload ? SharePath(folder + [files[i].lastPathComponent]) : path(rows[i], in: folder)
                    transfer = .init(upload: upload, name: path.name, index: i + 1, count: count)
                    let last = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
                    let update: FileProgress = { [weak self] done, total in
                        guard last.withLock({ stamp in
                            let now = ContinuousClock.now
                            if let stamp, now - stamp < .milliseconds(90), done != total { return false }
                            stamp = now
                            return true
                        }) else { return }
                        Task { @MainActor in
                            guard let self, self.batch == id, var value = self.transfer, value.index == i + 1,
                                  value.done <= done else { return }
                            value.done = done
                            value.total = total
                            self.transfer = value
                        }
                    }
                    if upload { _ = try await execute(.uploadFile(path, files[i], update)) }
                    else {
                        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [
                            .posixPermissions: 0o700, .protectionKey: FileProtectionType.complete
                        ])
                        directories.append(dir)
                        let url = dir.appendingPathComponent(path.name, isDirectory: false)
                        _ = try await execute(.downloadFile(path, url, update))
                        urls.append(url)
                    }
                }
                success = true
                temporary += directories
                if upload { notice = .uploaded(count) }
                return urls
            } catch {
                if !Task.isCancelled, batch == id { report(error) }
                return nil
            }
        }
        copying = task
        return task
    }
}
