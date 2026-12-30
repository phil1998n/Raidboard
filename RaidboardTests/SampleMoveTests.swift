// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class SampleMoveTests: XCTestCase {
    typealias Volume = SampleVolume
    let trips = ["Trips"]
    let lake = ["Trips", "Lake"]
    let note = ["Notes.txt"]

    private func allowed() async throws -> Volume.Scope {
        let value = try await DemoReader().read()
        return try XCTUnwrap(Volume.Scope(session: UUID(), profile: .tower, value: value))
    }

    private func start(_ source: inout Volume, _ target: inout Volume, _ owner: Volume.Scope,
                       path: Volume.Path = ["Trips"], folder: Volume.Path = [], name: String = "Photos") throws -> UUID {
        let revision = try XCTUnwrap(source.entry(at: path, scope: owner)?.id)
        let destination = try XCTUnwrap(target.folder(folder, scope: owner))
        return try source.startTransfer(path, revision: revision, to: destination, name: name,
                                        destination: target, scope: owner)
    }

    func testRenameAndMoveTreePreservesContentsButInvalidatesOldPaths() async throws {
        let owner = try await allowed()
        var volume = try Volume.sample(scope: owner)
        try volume.createFolder("Empty", in: lake, scope: owner)
        let original = try XCTUnwrap(volume.entry(at: lake + ["View.txt"], scope: owner))
        let file = try XCTUnwrap(volume.entry(at: note, scope: owner))
        let folder = try XCTUnwrap(volume.folder(lake, scope: owner))
        try volume.move(note, revision: file.id, to: folder, name: "it's * here.txt", scope: owner)
        XCTAssertNil(volume.entry(at: note, scope: owner))
        let parent = try XCTUnwrap(volume.entry(at: trips, scope: owner))
        let root = try XCTUnwrap(volume.folder([], scope: owner))
        try volume.move(trips, revision: parent.id, to: root, name: "New", scope: owner)
        let new = ["New", "Lake"]
        XCTAssertNil(volume.entry(at: lake, scope: owner))
        XCTAssertEqual(volume.entry(at: new + ["View.txt"], scope: owner)?.bytes, original.bytes)
        XCTAssertEqual(volume.entry(at: new + ["it's * here.txt"], scope: owner)?.bytes, file.bytes)
        XCTAssertTrue(volume.entry(at: new + ["Empty"], scope: owner)?.isFolder == true)
        XCTAssertThrowsError(try volume.move(new + ["View.txt"], revision: original.id, to: root, name: "old", scope: owner))
        XCTAssertTrue(volume.trash(scope: owner).isEmpty)
    }

    func testRejectsSelfDescendantsReservedNamesOccupiedFilesAndAliasedPaths() async throws {
        let owner = try await allowed()
        var volume = try Volume.sample(scope: owner)
        let revision = try XCTUnwrap(volume.entry(at: trips, scope: owner)?.id)
        let root = try XCTUnwrap(volume.folder([], scope: owner))
        for bad in ["Trips", "Notes.txt", "..", "x/y", ".Raidboard-Trash", "", String(repeating: "ü", count: 128)] {
            XCTAssertThrowsError(try volume.move(trips, revision: revision, to: root, name: bad, scope: owner))
        }
        XCTAssertThrowsError(try volume.move([], revision: UUID(), to: root, name: "new", scope: owner))
        for path in [trips, lake] {
            let folder = try XCTUnwrap(volume.folder(path, scope: owner))
            XCTAssertThrowsError(try volume.move(trips, revision: revision, to: folder, name: "new", scope: owner))
        }
        XCTAssertNil(volume.folder(note, scope: owner))
        XCTAssertNil(volume.folder(["system"], scope: owner))
        try volume.createFolder("café", in: [], scope: owner)
        let alias = "café".decomposedStringWithCanonicalMapping
        XCTAssertNil(volume.folder([alias], scope: owner))
        let revision2 = try XCTUnwrap(volume.entry(at: ["café"], scope: owner)?.id)
        XCTAssertThrowsError(try volume.move([alias], revision: revision2, to: root, name: "new", scope: owner))
        XCTAssertNotNil(volume.entry(at: lake + ["View.txt"], scope: owner))
    }

    func testStaleTargetFolderAndReusedSourceCannotChangeReplacement() async throws {
        let owner = try await allowed()
        var volume = try Volume.sample(scope: owner)
        let old = try XCTUnwrap(volume.folder(lake, scope: owner))
        let file = try XCTUnwrap(volume.entry(at: note, scope: owner))
        let lakeID = try XCTUnwrap(volume.entry(at: lake, scope: owner)?.id)
        let token = try volume.prepare(.move(lake, lakeID), scope: owner)
        try volume.confirm(token, scope: owner)
        try volume.createFolder("Lake", in: trips, scope: owner)
        XCTAssertThrowsError(try volume.move(note, revision: file.id, to: old, name: file.name, scope: owner))
        let fresh = try XCTUnwrap(volume.folder(lake, scope: owner))
        try volume.observe(.init(name: file.name, bytes: Data([1])), scope: owner)
        XCTAssertThrowsError(try volume.move(note, revision: file.id, to: fresh, name: file.name, scope: owner))
        XCTAssertEqual(volume.read(file.name, scope: owner), Data([1]))
        XCTAssertTrue(volume.list(in: lake, scope: owner).isEmpty)
    }

    func testDifferentDrivePublishesOnlyCompleteTreeAndNeverRemovesSource() async throws {
        let owner = try await allowed()
        var source = try Volume.sample(scope: owner)
        var target = try Volume(scope: owner, entries: [])
        try source.createFolder("Empty", in: trips, scope: owner)
        let copy = try start(&source, &target, owner)
        XCTAssertTrue(target.list(scope: owner).isEmpty)
        try source.finishTransfer(copy, into: &target, scope: owner)
        XCTAssertThrowsError(try source.finishTransfer(copy, into: &target, scope: owner))
        let path = lake + ["View.txt"]
        let original = try XCTUnwrap(source.entry(at: path, scope: owner))
        let result = try XCTUnwrap(target.entry(at: ["Photos", "Lake", "View.txt"], scope: owner))
        XCTAssertEqual(result.bytes, original.bytes)
        XCTAssertNotEqual(result.id, original.id)
        XCTAssertTrue(target.entry(at: ["Photos", "Empty"], scope: owner)?.isFolder == true)
        try source.createFolder("Late", in: lake, scope: owner)
        XCTAssertNil(target.entry(at: ["Photos", "Lake", "Late"], scope: owner))
        XCTAssertNotNil(source.entry(at: lake + ["Late"], scope: owner))
        XCTAssertTrue(source.trash(scope: owner).isEmpty)
    }

    func testChangedRemovedAndAddedDescendantsAbortWithoutPartialPublication() async throws {
        let owner = try await allowed()
        for change in 0...2 {
            var a = try Volume.sample(scope: owner)
            var b = try Volume(scope: owner, entries: [])
            let transfer = try start(&a, &b, owner)
            let path = lake + ["View.txt"]
            let file = try XCTUnwrap(a.entry(at: path, scope: owner))
            switch change {
            case 0: try a.observe(.init(name: file.name, bytes: Data([7])), in: lake, scope: owner)
            case 1:
                let token = try a.prepare(.move(path, file.id), scope: owner)
                try a.confirm(token, scope: owner)
            default: try a.createFolder("added", in: lake, scope: owner)
            }
            XCTAssertThrowsError(try a.finishTransfer(transfer, into: &b, scope: owner))
            XCTAssertTrue(b.list(scope: owner).isEmpty)
            XCTAssertNotNil(a.entry(at: trips, scope: owner))
        }
    }

    func testRejectedAndCancelledTransfersCannotBeRetriedOrRedirected() async throws {
        let owner = try await allowed()
        let other = try await allowed()
        var a = try Volume.sample(scope: owner)
        var b = try Volume(scope: owner, entries: [])
        var wrong = try Volume(scope: owner, entries: [])
        var foreign = try Volume(scope: other, entries: [])
        let foreignRoot = try XCTUnwrap(foreign.folder([], scope: other))
        let revision = try XCTUnwrap(a.entry(at: trips, scope: owner)?.id)
        XCTAssertThrowsError(try a.startTransfer(trips, revision: revision, to: foreignRoot,
                                                 name: "Other", destination: foreign, scope: owner))
        for reason in 0...4 {
            let id = try start(&a, &b, owner)
            switch reason {
            case 0: a.cancel(id)
            case 1: a.cancelAll()
            case 2: XCTAssertThrowsError(try a.finishTransfer(id, into: &wrong, scope: owner))
            case 3: XCTAssertThrowsError(try a.finishTransfer(id, into: &b, scope: nil))
            default: XCTAssertNil(a.folder([], scope: other))
            }
            XCTAssertThrowsError(try a.finishTransfer(id, into: &b, scope: owner))
            XCTAssertTrue(b.list(scope: owner).isEmpty)
            XCTAssertTrue(wrong.list(scope: owner).isEmpty)
            XCTAssertNotNil(a.entry(at: lake, scope: owner))
        }
    }

    func testConflictAtCompletionAndCopyReservationsKeepBothOriginals() async throws {
        let owner = try await allowed()
        var a = try Volume.sample(scope: owner)
        var b = try Volume(scope: owner, entries: [])
        let transfer = try start(&a, &b, owner)
        XCTAssertThrowsError(try start(&a, &b, owner))
        XCTAssertThrowsError(try a.enqueue("Notes.txt", to: "other", scope: owner))
        try b.observe(.init(name: "Photos", bytes: Data([99])), scope: owner)
        XCTAssertThrowsError(try a.finishTransfer(transfer, into: &b, scope: owner))
        XCTAssertEqual(b.read("Photos", scope: owner), Data([99]))
        XCTAssertNotNil(a.entry(at: lake, scope: owner))
        let job = try a.enqueue("Notes.txt", to: "Later", scope: owner)
        let root = try XCTUnwrap(a.folder([], scope: owner))
        let old = try XCTUnwrap(a.entry(at: trips, scope: owner))
        XCTAssertThrowsError(try a.move(trips, revision: old.id, to: root, name: "Later", scope: owner))
        XCTAssertThrowsError(try start(&a, &b, owner, name: "Another"))
        a.cancel(job)
        let next = try start(&a, &b, owner, name: "Another")
        a.cancel(transfer)
        try a.finishTransfer(next, into: &b, scope: owner)
    }

    func testFreeSpaceIsCheckedAgainIncludingTrash() async throws {
        let owner = try await allowed()
        var a = try Volume.sample(scope: owner)
        let size = try XCTUnwrap(a.entry(at: note, scope: owner)?.bytes.count)
        var b = try Volume(scope: owner, entries: [], capacity: size)
        let transfer = try start(&a, &b, owner, path: note)
        let extra = Volume.Entry(name: "x", bytes: Data([1]))
        try b.observe(extra, scope: owner)
        let id = try XCTUnwrap(b.entry(at: ["x"], scope: owner)?.id)
        let token = try b.prepare(.move(["x"], id), scope: owner)
        try b.confirm(token, scope: owner)
        XCTAssertThrowsError(try a.finishTransfer(transfer, into: &b, scope: owner)) {
            XCTAssertEqual($0 as? Volume.Failure, .noSpace)
        }
        XCTAssertThrowsError(try start(&a, &b, owner, path: note))
        XCTAssertTrue(b.list(scope: owner).isEmpty)
        XCTAssertEqual(b.trash(scope: owner).count, 1)
        XCTAssertNotNil(a.entry(at: note, scope: owner))
    }

    func testCancelledTaskCannotPublishMoveOrCopy() async throws {
        let owner = try await allowed()
        let run = Task {
            var a = try Volume.sample(scope: owner)
            let root = try XCTUnwrap(a.folder([], scope: owner))
            let path = ["Notes.txt"]
            let file = try XCTUnwrap(a.entry(at: path, scope: owner))
            var b = a
            let job = try b.enqueue(file.name, to: "other", scope: owner)
            try b.advance(job, scope: owner, limit: 500)
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertThrowsError(try a.move(path, revision: file.id, to: root, name: "x", scope: owner))
            XCTAssertNotNil(a.entry(at: path, scope: owner))
            XCTAssertNil(a.read("x", scope: owner))
            XCTAssertThrowsError(try b.finish(job, scope: owner))
            XCTAssertNil(b.read("other", scope: owner))
            XCTAssertEqual(b.stagedBytes, 0)
        }
        try await run.value
    }

    func testDestinationCancellationAndLostAccessInvalidateStagedTransfer() async throws {
        let owner = try await allowed()
        var a = try Volume.sample(scope: owner)
        var b = try Volume(scope: owner, entries: [])
        for loss in [true, false] {
            let id = try start(&a, &b, owner)
            if loss { XCTAssertNil(b.folder([], scope: nil)) }
            else { b.cancelAll() }
            XCTAssertThrowsError(try a.finishTransfer(id, into: &b, scope: owner))
            XCTAssertTrue(b.list(scope: owner).isEmpty)
            XCTAssertNotNil(a.entry(at: lake, scope: owner))
        }
    }

    func testLateFailureOfCanceledRequestDoesNotCancelNewTransfer() async throws {
        let owner = try await allowed()
        var a = try Volume.sample(scope: owner)
        var b = try Volume(scope: owner, entries: [])
        let previous = try start(&a, &b, owner)
        a.cancel(previous)
        let current = try start(&a, &b, owner)
        XCTAssertThrowsError(try a.finishTransfer(previous, into: &b, scope: nil))
        try a.finishTransfer(current, into: &b, scope: owner)
        XCTAssertNotNil(b.entry(at: ["Photos", "Lake"], scope: owner))
    }
}
