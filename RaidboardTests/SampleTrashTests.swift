// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

final class SampleTrashTests: XCTestCase {
    typealias Volume = SampleVolume
    let lake = ["Trips", "Lake"]
    let note = ["Notes.txt"]

    private func scope() async throws -> Volume.Scope {
        let value = try await DemoReader().read()
        return try XCTUnwrap(Volume.Scope(session: UUID(), profile: .tower, value: value))
    }

    private func request(_ path: [String], _ volume: inout Volume, _ owner: Volume.Scope) throws -> UUID {
        let entry = try XCTUnwrap(volume.entry(at: path, scope: owner))
        return try volume.prepare(.move(path, entry.id), scope: owner)
    }

    @discardableResult
    private func move(_ path: [String], _ volume: inout Volume, _ owner: Volume.Scope) throws -> UUID {
        let token = try request(path, &volume, owner)
        try volume.confirm(token, scope: owner)
        return try XCTUnwrap(volume.trash(scope: owner).first { $0.original == path }?.id)
    }

    func testMissingParentsAndConflictingFolderRestoreKeepBothTrees() async throws {
        let owner = try await scope()
        var volume = try Volume.sample(scope: owner)
        let path = lake + ["View.txt"]
        let original = try XCTUnwrap(volume.entry(at: path, scope: owner))
        let child = try move(lake, &volume, owner)
        let parent = try move(["Trips"], &volume, owner)
        XCTAssertEqual(volume.trash(scope: owner).count, 2)
        XCTAssertNil(volume.entry(at: path, scope: owner))
        XCTAssertEqual(try volume.restore(child, scope: owner), lake)
        XCTAssertEqual(try volume.restore(parent, scope: owner), ["Trips (2)"])
        XCTAssertTrue(volume.list(in: ["Trips (2)"], scope: owner).isEmpty)
        let restored = try XCTUnwrap(volume.entry(at: path, scope: owner))
        XCTAssertEqual(restored.bytes, original.bytes)
        XCTAssertNotEqual(restored.id, original.id)
        XCTAssertTrue(volume.trash(scope: owner).isEmpty)
        XCTAssertThrowsError(try volume.restore(child, scope: owner))
        XCTAssertThrowsError(try volume.prepare(.move(path, original.id), scope: owner))
    }

    func testAuthorizationLossAndCanceledOrSupersededConfirmationsAreFinal() async throws {
        let owner = try await scope()
        let other = try await scope()
        var volume = try Volume.sample(scope: owner)
        for missing in [nil, other] {
            let token = try request(note, &volume, owner)
            XCTAssertThrowsError(try volume.confirm(token, scope: missing))
            XCTAssertThrowsError(try volume.confirm(token, scope: owner))
            let abandoned = try request(note, &volume, owner)
            XCTAssertTrue(volume.trash(scope: missing).isEmpty)
            XCTAssertThrowsError(try volume.confirm(abandoned, scope: owner))
            XCTAssertNotNil(volume.entry(at: note, scope: owner))
        }
        let first = try request(note, &volume, owner)
        let second = try request(lake, &volume, owner)
        XCTAssertThrowsError(try volume.confirm(first, scope: owner))
        volume.cancelChange(second)
        XCTAssertThrowsError(try volume.confirm(second, scope: owner))
        XCTAssertTrue(volume.trash(scope: owner).isEmpty)
        let pending = try request(note, &volume, owner)
        try volume.observe(.init(name: "Notes.txt", bytes: Data([2])), scope: owner)
        XCTAssertThrowsError(try volume.confirm(pending, scope: owner))
        XCTAssertEqual(volume.read("Notes.txt", scope: owner), Data([2]))
    }

    func testTrashIdentityCannotCrossVolumeOrBeReplayedAfterRestore() async throws {
        let owner = try await scope()
        let other = try await scope()
        var volume = try Volume.sample(scope: owner)
        var another = try Volume.sample(scope: owner)
        let id = try move(note, &volume, owner)
        let pending = try volume.prepare(.erase(id), scope: owner)
        XCTAssertThrowsError(try another.restore(id, scope: owner))
        XCTAssertThrowsError(try another.confirm(pending, scope: owner))
        XCTAssertThrowsError(try volume.restore(id, scope: other))
        XCTAssertTrue(volume.trash(scope: other).isEmpty)
        XCTAssertThrowsError(try volume.confirm(pending, scope: owner))
        let stale = try volume.prepare(.erase(id), scope: owner)
        XCTAssertEqual(try volume.restore(id, scope: owner), note)
        let fresh = try move(note, &volume, owner)
        XCTAssertNotEqual(id, fresh)
        XCTAssertThrowsError(try volume.confirm(stale, scope: owner))
        XCTAssertThrowsError(try volume.prepare(.erase(id), scope: owner))
        let erase = try volume.prepare(.erase(fresh), scope: owner)
        try volume.confirm(erase, scope: owner)
        XCTAssertThrowsError(try volume.confirm(erase, scope: owner))
        XCTAssertThrowsError(try volume.restore(fresh, scope: owner))
    }

    func testRootAndInvalidOrAliasedAncestorsNeverResolve() async throws {
        let owner = try await scope()
        var volume = try Volume.sample(scope: owner)
        for bad in [[], [".."], ["system", "docker.img"], ["media", "Trips"], ["Trips/Lake"], ["Trips", ".."]] {
            XCTAssertThrowsError(try volume.prepare(.move(bad, UUID()), scope: owner))
        }
        for bad in [".", "..", "", "/\u{301}", ".Raidboard-Trash", "Trips", "Notes.txt", "a/b"] {
            XCTAssertThrowsError(try volume.createFolder(bad, in: [], scope: owner))
        }
        try volume.createFolder("café", in: [], scope: owner)
        let alias = "café".decomposedStringWithCanonicalMapping
        XCTAssertThrowsError(try volume.createFolder("other", in: [alias], scope: owner))
        XCTAssertThrowsError(try volume.createFolder("other", in: note, scope: owner))
        XCTAssertThrowsError(try volume.createFolder("other", in: ["..", "system"], scope: owner))
        XCTAssertThrowsError(try volume.createFolder("other", in: lake, scope: nil))
        XCTAssertThrowsError(try volume.observe(.init(name: "Trips", bytes: Data()), scope: owner))
        XCTAssertNotNil(volume.entry(at: lake, scope: owner))
    }

    func testInFlightSourceAndDestinationCannotBeDisplaced() async throws {
        let owner = try await scope()
        var volume = try Volume.sample(scope: owner)
        let moving = try request(note, &volume, owner)
        let job = try volume.enqueue("Notes.txt", to: "other", scope: owner)
        try volume.advance(job, scope: owner, limit: 500)
        XCTAssertThrowsError(try volume.confirm(moving, scope: owner))
        XCTAssertThrowsError(try request(note, &volume, owner))
        XCTAssertThrowsError(try volume.createFolder("other", in: [], scope: owner))
        try volume.finish(job, scope: owner)
        let id = try move(["other"], &volume, owner)
        let retry = try volume.enqueue("Playlist.txt", to: "other", scope: owner)
        XCTAssertEqual(try volume.restore(id, scope: owner), ["other (2)"])
        try volume.advance(retry, scope: owner, limit: 500)
        try volume.finish(retry, scope: owner)
        XCTAssertEqual(volume.read("other", scope: owner), volume.read("Playlist.txt", scope: owner))
        XCTAssertEqual(volume.read("other (2)", scope: owner), volume.read("Notes.txt", scope: owner))
    }

    func testRestoreShortensUTF8BeforeExtensionAndSkipsExistingNames() async throws {
        let owner = try await scope()
        let long = String(repeating: "ü", count: 125) + ".txt"
        let next = String(repeating: "ü", count: 123)
        var volume = try Volume(scope: owner, entries: [.init(name: long, bytes: Data([8]))])
        let id = try move([long], &volume, owner)
        try volume.observe(.init(name: long, bytes: Data([9])), scope: owner)
        try volume.createFolder(next + " (2).txt", in: [], scope: owner)
        let path = try volume.restore(id, scope: owner)
        XCTAssertEqual(path, [next + " (3).txt"])
        XCTAssertEqual(volume.entry(at: path, scope: owner)?.bytes, Data([8]))
        XCTAssertEqual(volume.read(long, scope: owner), Data([9]))
    }

    func testBlockedParentLeavesTrashIntact() async throws {
        let owner = try await scope()
        var volume = try Volume.sample(scope: owner)
        let child = try move(lake, &volume, owner)
        try move(["Trips"], &volume, owner)
        try volume.observe(.init(name: "Trips", bytes: Data([1])), scope: owner)
        XCTAssertThrowsError(try volume.restore(child, scope: owner))
        XCTAssertEqual(volume.trash(scope: owner).count, 2)
        XCTAssertEqual(volume.read("Trips", scope: owner), Data([1]))
    }

    func testInterruptedCopyCannotReviveAnOldMoveConfirmation() async throws {
        let owner = try await scope()
        var volume = try Volume.sample(scope: owner)
        let token = try request(note, &volume, owner)
        let job = try volume.enqueue("Notes.txt", to: "other", scope: owner)
        volume.cancel(job)
        XCTAssertThrowsError(try volume.confirm(token, scope: owner))
        XCTAssertNotNil(volume.entry(at: note, scope: owner))
    }

    func testAncestorRevisionChangesWhenDescendantsChange() async throws {
        let owner = try await scope()
        var volume = try Volume.sample(scope: owner)
        let path = ["Trips"]
        let first = try XCTUnwrap(volume.entry(at: path, scope: owner))
        try volume.createFolder("More", in: lake, scope: owner)
        XCTAssertThrowsError(try volume.prepare(.move(path, first.id), scope: owner))
        let second = try XCTUnwrap(volume.entry(at: path, scope: owner))
        let item = try move(lake + ["More"], &volume, owner)
        XCTAssertThrowsError(try volume.prepare(.move(path, second.id), scope: owner))
        let third = try XCTUnwrap(volume.entry(at: path, scope: owner))
        _ = try volume.restore(item, scope: owner)
        XCTAssertThrowsError(try volume.prepare(.move(path, third.id), scope: owner))
    }

    func testSameNameItemsHaveStableDistinctNumbersAndContentCounts() async throws {
        let owner = try await scope()
        var volume = try Volume.sample(scope: owner)
        let first = try move(["Trips"], &volume, owner)
        try volume.createFolder("Trips", in: [], scope: owner)
        let second = try move(["Trips"], &volume, owner)
        let items = volume.trash(scope: owner)
        XCTAssertEqual(items.map(\.number), [2, 1])
        XCTAssertEqual(items.map(\.itemCount), [0, 2])
        XCTAssertEqual(try volume.restore(second, scope: owner), ["Trips"])
        let third = try move(["Trips"], &volume, owner)
        XCTAssertEqual(volume.trash(scope: owner).map(\.number), [3, 1])
        XCTAssertEqual(try volume.restore(first, scope: owner), ["Trips"])
        XCTAssertNotNil(volume.entry(at: lake + ["View.txt"], scope: owner))
        XCTAssertEqual(volume.trash(scope: owner).map(\.id), [third])
    }
}
