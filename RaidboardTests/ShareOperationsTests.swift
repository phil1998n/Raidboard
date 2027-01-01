// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

private final class FileLab: ShareIO {
    var folders: Set<String> = ["/mnt/user","/mnt/user/media"]
    var files = [String:Data]()
    var race = false
    func info(_ path: String) -> (kind: ShareEntry.Kind, size: UInt64?)? {
        if folders.contains(path) { return (.directory, nil) }
        return files[path].map { (.file, UInt64($0.count)) }
    }
    func list(_ path: String) -> [String] {
        (Array(folders) + files.keys).filter { ($0 as NSString).deletingLastPathComponent == path }
            .map { ($0 as NSString).lastPathComponent }.sorted()
    }
    func read(_ path: String, limit: Int) throws -> Data {
        guard let data = files[path], data.count <= limit else { throw ShareFileError.unreadable }
        return data
    }
    func create(_ path: String) throws {
        guard info(path) == nil else { throw ShareFileError.conflict }
        folders.insert(path)
    }
    func putNew(_ path: String, data: Data) throws {
        guard info(path) == nil else { throw ShareFileError.conflict }
        files[path] = data
    }
    func renameExclusive(_ source: String, _ destination: String) throws {
        if race { files[destination] = Data([9]) }
        guard info(destination) == nil else { throw ShareFileError.conflict }
        guard let data = files.removeValue(forKey: source) else { throw ShareFileError.missing }
        files[destination] = data
    }
}

final class ShareOperationsTests: XCTestCase {
    func testListCreateUploadCopyMoveTrashRestoreAndDownload() throws {
        let io = FileLab()
        let service = ShareOperations(io: io, current: { true })
        let share = try SharePath(["media"])
        let folder = try share.child("photos")
        let path = try folder.child("hello")
        let second = try folder.child("second")
        let renamed = try share.child("renamed")
        let data = Data("test".utf8)
        XCTAssertEqual(try service.run(.createFolder(folder)), .saved(folder))
        XCTAssertEqual(try service.run(.upload(path, data)), .saved(path))
        XCTAssertEqual(try service.run(.copy(path, second)), .saved(second))
        XCTAssertThrowsError(try service.run(.upload(second, Data())))
        XCTAssertEqual(try service.run(.move(second, renamed)), .saved(renamed))
        guard case .trashed(let item) = try service.run(.trash(renamed)) else { return XCTFail() }
        XCTAssertEqual(try service.run(.bin("media")), .items([item]))
        XCTAssertEqual(try service.run(.list(share)), .entries([ShareEntry(path: folder, kind: .directory, size: nil)]))
        XCTAssertEqual(try service.run(.restore(item)), .saved(renamed))
        XCTAssertEqual(try service.run(.download(renamed)), .data(data))
        XCTAssertEqual(try service.run(.bin("media")), .items([]))
    }

    func testConflictingPublicationAndRevokedWritesNeverOverwrite() throws {
        let io = FileLab()
        let path = try SharePath(["media", "target"])
        XCTAssertThrowsError(try ShareOperations(io: io, current: { false }).run(.upload(path, Data([1]))))
        XCTAssertTrue(io.files.isEmpty)
        io.race = true
        XCTAssertThrowsError(try ShareOperations(io: io, current: { true }).run(.upload(path, Data([2]))))
        XCTAssertEqual(io.files[path.absolute], Data([9]))
    }

    func testTrashMetadataCannotEscapeShareOrOverwriteExistingFile() throws {
        let io = FileLab()
        let service = ShareOperations(io: io, current: { true })
        let path = try SharePath(["media", "ok"])
        _ = try service.run(.upload(path, Data([1])))
        guard case .trashed(let item) = try service.run(.trash(path)) else { return XCTFail() }
        _ = try service.run(.upload(path, Data([2])))
        XCTAssertThrowsError(try service.run(.restore(item)))
        io.files["/mnt/user/media/.Raidboard-Trash/" + item.id + "/origin"] = Data("../other/ok".utf8)
        XCTAssertThrowsError(try service.run(.restore(item)))
        XCTAssertEqual(io.files[path.absolute], Data([2]))
    }
}
