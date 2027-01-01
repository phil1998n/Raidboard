// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
import os
@testable import Raidboard

private final class StreamLab: ShareIO {
    var folders: Set<String> = ["/mnt/user", "/mnt/user/media"]
    var files = [String: Data]()
    var links = Set<String>()
    var maxBlock = 0
    var stop = false
    var interrupt = false
    func info(_ path: String) -> (kind: ShareEntry.Kind, size: UInt64?)? {
        if links.contains(path) { return (.link, nil) }
        if folders.contains(path) { return (.directory, nil) }
        return files[path].map { (.file, UInt64($0.count)) }
    }
    func modified(_ path: String) -> Date? { Date(timeIntervalSince1970: 12345) }
    func list(_ path: String) -> [String] {
        (Array(folders) + files.keys + Array(links)).filter { ($0 as NSString).deletingLastPathComponent == path }
            .map { ($0 as NSString).lastPathComponent }.sorted()
    }
    func stream(_ path: String, receive: (Data) throws -> Void) throws {
        let data = try XCTUnwrap(files[path])
        for offset in stride(from: 0, to: data.count, by: 32768) {
            if interrupt && offset > 0 { throw CancellationError() }
            try receive(data.subdata(in: offset..<min(data.count, offset + 32768)))
        }
    }
    func writeNew(_ path: String, next: () throws -> Data?) throws {
        try putNew(path, data: Data())
        do {
            while let block = try next() {
                maxBlock = max(maxBlock, block.count)
                files[path]?.append(block)
                if interrupt { stop = true }
            }
        } catch { discardPart(path); throw error }
    }
    func discardPart(_ path: String) { files[path] = nil }
    func read(_ path: String, limit: Int) throws -> Data { try XCTUnwrap(files[path]) }
    func create(_ path: String) { folders.insert(path) }
    func putNew(_ path: String, data: Data) throws {
        guard info(path) == nil else { throw ShareFileError.conflict }
        files[path] = data
    }
    func renameExclusive(_ source: String, _ destination: String) throws {
        guard info(destination) == nil else { throw ShareFileError.conflict }
        if folders.remove(source) != nil { folders.insert(destination) }
        else { files[destination] = try XCTUnwrap(files.removeValue(forKey: source)) }
    }
    func remove(_ path: String, directory: Bool) throws {
        if directory {
            guard list(path).isEmpty else { throw ShareFileError.changed }
            folders.remove(path)
        } else { files[path] = nil }
    }
}

final class FileStreamingTests: XCTestCase {
    func testLargeUploadConflictAndProtectedDownloadCleanup() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source")
        let bytes = 26 * 1024 * 1024 + 19
        try Data(repeating: 93, count: bytes).write(to: source)
        let io = StreamLab()
        let service = ShareOperations(io: io, current: { !io.stop })
        let path = try SharePath(["media","test.bin"])
        io.files[path.absolute] = Data([4])
        let target = try SharePath(["media","test (2).bin"])
        let out = dir.appendingPathComponent(target.name)
        let counts = OSAllocatedUnfairLock(initialState: [Int64]())
        let track: FileProgress = { done, _ in counts.withLock { $0.append(done) } }
        XCTAssertThrowsError(try service.run(.uploadFile(path, dir, track)))
        XCTAssertEqual(try service.run(.uploadFile(path, source, track)), .saved(target))
        XCTAssertEqual(io.files[path.absolute], Data([4]))
        XCTAssertEqual(io.maxBlock, 32768)
        XCTAssertEqual(counts.withLock { $0.last }, Int64(bytes))
        XCTAssertEqual(try service.run(.downloadFile(target, out, track)), .saved(target))
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: source.path, andPath: out.path))
        try FileManager.default.removeItem(at: out)
        io.interrupt = true
        XCTAssertThrowsError(try service.run(.downloadFile(target, out, track)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        XCTAssertThrowsError(try service.run(.uploadFile(path, source, track)))
        XCTAssertFalse(io.files.keys.contains { $0.contains(".raidboard-part-") })
    }

    func testOnlyMatchingTrashCanBeRemovedAndLinksAreNeverTraversed() throws {
        let io = StreamLab()
        let service = ShareOperations(io: io, current: { true })
        let path = try SharePath(["media","folder"])
        io.create(path.absolute)
        io.links.insert("/mnt/user/media/link")
        guard case .entries(let list) = try service.run(.list(path.parent)) else { return XCTFail() }
        XCTAssertEqual(list.last?.kind, .link)
        XCTAssertNotNil(list.first?.modified)
        XCTAssertThrowsError(try service.run(.trash(SharePath(["media","link"]))))
        guard case .trashed(let item) = try service.run(.trash(path)) else { return XCTFail() }
        XCTAssertEqual(item.origin, ["media"])
        XCTAssertTrue(item.isFolder)
        XCTAssertNotNil(item.deleted)
        let root = "/mnt/user/media/.Raidboard-Trash/" + item.id + "/files/folder"
        io.files[root + "/a"] = Data([8])
        io.links.insert(root + "/z")
        XCTAssertThrowsError(try service.run(.deleteForever(item)))
        XCTAssertNotNil(io.files[root + "/a"])
        io.links.remove(root + "/z")
        let forged = TrashItem(share: item.share, id: "../" + item.id, name: item.name, origin: item.origin)
        XCTAssertThrowsError(try service.run(.deleteForever(forged)))
        _ = try service.run(.deleteForever(item))
        XCTAssertNil(io.files[root + "/a"])
        XCTAssertEqual(try service.run(.bin(item.share)), .items([]))
    }
}

extension ConnectedToolsTests {
    func testFileEntryIgnoresOldFolderStopsBatchAndRemovesPreview() async throws {
        let wire = try ChannelFixture([1])
        let env = try await environment(wire)
        let tools = ConnectedTools(env)
        let model = tools.files()
        let moves = OSAllocatedUnfairLock(initialState: [String]())
        await wire.responding { job in
            switch job {
            case .list(let path):
                if path.name == "slow" { try? await Task.sleep(for: .milliseconds(120)) }
                return .entries([ShareEntry(path: try path.child(path.name + ".bin"), kind: .file, size: 1)])
            case .move(let source, let destination):
                moves.withLock { $0.append(source.name) }
                if source.name == "b" { throw ShareFileError.conflict }
                return .saved(destination)
            case .downloadFile(let path, let url, let progress):
                try Data([1]).write(to: url)
                progress(1,1)
                return .saved(path)
            default: throw ShareFileError.invalid
            }
        }
        model.connect()
        try await waitUntil { if case .confirmHost = model.stage { return true }; return false }
        model.trustHost()
        try await waitUntil { model.stage == .login(rejected: false) }
        model.signIn(password: UUID().uuidString)
        try await waitUntil { model.stage == .open }
        XCTAssertEqual(model.access, .readOnly)
        model.open(["system"])
        XCTAssertEqual(model.access, .readOnly)
        model.open(["domains"])
        XCTAssertEqual(model.access, .care)
        model.open(["slow"])
        await Task.yield()
        model.open(["media"])
        XCTAssertEqual(model.folder, ["media"])
        XCTAssertNil(model.entries)
        try await waitUntil { model.entries != nil }
        XCTAssertEqual(model.entries?.first?.name, "media.bin")
        model.move(["a","b","c"].map { FileRow(name: $0, kind: .file) }, from: ["media","source"])
        try await waitUntil { !model.busy }
        XCTAssertEqual(model.problem, .exists)
        XCTAssertEqual(moves.withLock { $0 }, ["a","b"])
        let downloaded = await model.download(model.entries ?? [])
        let url = try XCTUnwrap(downloaded?.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        tools.end()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
