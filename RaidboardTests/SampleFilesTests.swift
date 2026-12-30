// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class SampleFilesTests: XCTestCase {
    typealias Volume = SampleVolume
    let content = Data("abcd".utf8)
    let session = UUID()

    private func allowed() async throws -> Volume.Scope {
        let value = try await DemoReader().read()
        return try XCTUnwrap(Volume.Scope(session: session, profile: .tower, value: value))
    }

    private func make(_ scope: Volume.Scope) throws -> Volume {
        try Volume(scope: scope, entries: [.init(name: "a", bytes: content)])
    }

    func testNamesAreSingleComponentsAndReservedNamesAreRejected() async throws {
        let scope = try await allowed()
        var volume = try make(scope)
        for name in ["", "/", "../other", ".", "..", ".Raidboard-Trash", ".raidboard-trash",
                     "sub/file", "file\0", "\u{fffd}", String(repeating: "ü", count: 128)] {
            XCTAssertThrowsError(try volume.enqueue("a", to: name, scope: scope), name)
        }
        let literal = "it's * here (ä).txt"
        let id = try volume.enqueue("a", to: literal, scope: scope)
        try volume.advance(id, scope: scope, limit: 4)
        try volume.finish(id, scope: scope)
        XCTAssertEqual(volume.read(literal, scope: scope), content)
        XCTAssertEqual(volume.read("a", scope: scope), content)
    }

    func testMissingRightsWrongShareAndStoppedArrayDenyEvenStarting() async throws {
        let source = DemoReader()
        let tower = try await source.read()
        let studio = try await DemoReader(profile: .studio).read()
        XCTAssertNil(Volume.Scope(session: session, profile: .studio, value: tower))
        XCTAssertNil(Volume.Scope(session: session, profile: .tower, value: studio))
        for (op, from, to) in [(ReadOperation.array, "STARTED", "STOPPED"),
                               (.shares, "media", "system"), (.shares, "s3", "s4"), (.me, "SHARE", "OTHER")] {
            let json = String(decoding: try source.bytes(op), as: UTF8.self)
            XCTAssertTrue(json.contains(from))
            let changed = try await DemoReader(overrides: [op: Data(json.replacingOccurrences(of: from, with: to).utf8)]).read()
            XCTAssertNil(Volume.Scope(session: session, profile: .tower, value: changed))
        }
    }

    func testCancelAtEachBoundaryPreservesOriginalAndAllowsRetry() async throws {
        let scope = try await allowed()
        for written in [0, 2, 4] {
            var volume = try make(scope)
            let id = try volume.enqueue("a", to: "b", scope: scope)
            if written > 0 { try volume.advance(id, scope: scope, limit: written) }
            XCTAssertNil(volume.read("b", scope: scope))
            volume.cancel(id)
            XCTAssertThrowsError(try volume.finish(id, scope: scope))
            XCTAssertEqual(volume.read("a", scope: scope), content)
            XCTAssertNil(volume.read("b", scope: scope))
            XCTAssertEqual(volume.stagedBytes, 0)
            let retry = try volume.enqueue("a", to: "b", scope: scope)
            try volume.advance(retry, scope: scope, limit: 4)
            try volume.finish(retry, scope: scope)
            XCTAssertEqual(volume.read("b", scope: scope), content)
            XCTAssertThrowsError(try volume.finish(retry, scope: scope))
        }
    }

    func testWrongLengthsAndInterruptedTransferNeverPublish() async throws {
        let scope = try await allowed()
        for size in [0, 2, 5, Int.max] {
            var volume = try make(scope)
            XCTAssertThrowsError(try volume.enqueue("a", to: "b", scope: scope, expected: size))
            XCTAssertNil(volume.read("b", scope: scope))
        }
        var interrupted = try make(scope)
        let id = try interrupted.enqueue("a", to: "b", scope: scope)
        try interrupted.advance(id, scope: scope, limit: 2)
        XCTAssertThrowsError(try interrupted.finish(id, scope: scope))
        XCTAssertEqual(interrupted.stagedBytes, 0)
        XCTAssertNil(interrupted.read("b", scope: scope))
        XCTAssertEqual(interrupted.read("a", scope: scope), content)
    }

    func testWaitingAndActiveJobsCancelIndependently() async throws {
        let scope = try await allowed()
        var volume = try make(scope)
        let first = try volume.enqueue("a", to: "b", scope: scope)
        let second = try volume.enqueue("a", to: "c", scope: scope)
        XCTAssertThrowsError(try volume.advance(second, scope: scope, limit: 1))
        try volume.advance(first, scope: scope, limit: 2)
        volume.cancel(second)
        XCTAssertEqual(volume.stagedBytes, 2)
        let third = try volume.enqueue("a", to: "d", scope: scope)
        volume.cancel(first)
        try volume.advance(third, scope: scope, limit: 4)
        try volume.finish(third, scope: scope)
        XCTAssertEqual(volume.read("d", scope: scope), content)
        XCTAssertNil(volume.read("b", scope: scope))
        XCTAssertNil(volume.read("c", scope: scope))
    }

    func testConflictAndChangedSourceLeaveNewerContentUntouched() async throws {
        let scope = try await allowed()
        for changed in ["a", "b"] {
            var volume = try make(scope)
            XCTAssertThrowsError(try volume.enqueue("a", to: "a", scope: scope))
            let job = try volume.enqueue("a", to: "b", scope: scope)
            try volume.advance(job, scope: scope, limit: 4)
            let replacement = Data("ABCD".utf8)
            try volume.observe(.init(name: changed, bytes: replacement), scope: scope)
            XCTAssertThrowsError(try volume.finish(job, scope: scope))
            XCTAssertEqual(volume.read(changed, scope: scope), replacement)
            XCTAssertEqual(volume.stagedBytes, 0)
            if changed == "a" { XCTAssertNil(volume.read("b", scope: scope)) }
            else { XCTAssertEqual(volume.read("a", scope: scope), content) }
        }
    }

    func testSessionLossOrDisconnectStopsWaitingAndActiveCopies() async throws {
        let scope = try await allowed()
        let value = try await DemoReader().read()
        let another = try XCTUnwrap(Volume.Scope(session: UUID(), profile: .tower, value: value))
        for lost in [nil, another] {
            var volume = try make(scope)
            let first = try volume.enqueue("a", to: "b", scope: scope)
            let second = try volume.enqueue("a", to: "c", scope: scope)
            try volume.advance(first, scope: scope, limit: 4)
            XCTAssertThrowsError(try volume.finish(first, scope: lost))
            XCTAssertThrowsError(try volume.advance(second, scope: scope, limit: 1))
            XCTAssertEqual(volume.stagedBytes, 0)
            XCTAssertNil(volume.read("b", scope: scope))
            XCTAssertNil(volume.read("a", scope: lost))
            XCTAssertEqual(volume.read("a", scope: scope), content)
        }
    }

    func testReadOrListingAfterAccessLossCancelsEveryJob() async throws {
        let scope = try await allowed()
        for reading in [true, false] {
            var volume = try make(scope)
            let first = try volume.enqueue("a", to: "b", scope: scope)
            let second = try volume.enqueue("a", to: "c", scope: scope)
            try volume.advance(first, scope: scope, limit: 4)
            if reading { XCTAssertNil(volume.read("a", scope: nil)) }
            else { XCTAssertTrue(volume.list(scope: nil).isEmpty) }
            XCTAssertEqual(volume.stagedBytes, 0)
            XCTAssertThrowsError(try volume.finish(first, scope: scope))
            XCTAssertThrowsError(try volume.advance(second, scope: scope, limit: 1))
            XCTAssertNil(volume.read("b", scope: scope))
        }
    }

    func testDisplayTrimmingCannotAuthorizeAnotherShare() async throws {
        let bytes = try DemoReader().bytes(.shares)
        let changed = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "media", with: " media ")
        let value = try await DemoReader(overrides: [.shares: Data(changed.utf8)]).read()
        XCTAssertNil(Volume.Scope(session: session, profile: .tower, value: value))
    }

    func testCanonicalEquivalenceCannotBypassSourceValidation() async throws {
        let scope = try await allowed()
        let short = String(repeating: "é", count: 127)
        let long = short.decomposedStringWithCanonicalMapping
        XCTAssertGreaterThan(long.utf8.count, 255)
        var volume = try Volume(scope: scope, entries: [.init(name: short, bytes: content)])
        XCTAssertNil(volume.read(long, scope: scope))
        XCTAssertThrowsError(try volume.enqueue(long, to: "b", scope: scope))
    }

    func testObservedUnicodeAliasCannotReplaceOriginal() async throws {
        let scope = try await allowed()
        let name = "café"
        let alias = name.decomposedStringWithCanonicalMapping
        var volume = try Volume(scope: scope, entries: [.init(name: name, bytes: content)])
        XCTAssertThrowsError(try volume.observe(.init(name: alias, bytes: Data("other".utf8)), scope: scope))
        XCTAssertEqual(volume.read(name, scope: scope), content)
        XCTAssertNil(volume.read(alias, scope: scope))
    }

    func testZeroLengthAndChunkedLargeData() async throws {
        let scope = try await allowed()
        for data in [Data(), Data(repeating: 0x7d, count: 1_048_579)] {
            var volume = try Volume(scope: scope, entries: [.init(name: "a", bytes: data)])
            let job = try volume.enqueue("a", to: "b", scope: scope, expected: data.count)
            for _ in stride(from: 0, to: data.count, by: 32_768) {
                try volume.advance(job, scope: scope, limit: 32_768)
                XCTAssertNil(volume.read("b", scope: scope))
            }
            try volume.finish(job, scope: scope)
            XCTAssertEqual(volume.read("b", scope: scope), data)
            XCTAssertEqual(volume.read("a", scope: scope), data)
        }
    }

    func testComponentValidationChecksScalarsWithinGraphemeClusters() async throws {
        let scope = try await allowed()
        var volume = try make(scope)
        for name in ["foo/\u{0301}child", "foo\u{fffd}\u{0301}", "a/\u{fe0f}"] {
            XCTAssertThrowsError(try volume.enqueue("a", to: name, scope: scope), name)
        }
    }

    func testSampleHasASeparateFolderAlongsideOriginalFiles() async throws {
        let scope = try await allowed()
        var volume = try Volume.sample(scope: scope)
        XCTAssertEqual(volume.list(scope: scope).map(\.name), ["Notes.txt", "Playlist.txt", "Trips"])
        XCTAssertNil(volume.read("Trips", scope: scope))
        XCTAssertThrowsError(try volume.enqueue("Trips", to: "other", scope: scope))
    }

    func testReappearingOriginalCannotReviveAStaleTransfer() async throws {
        let owner = try await allowed()
        var volume = try make(owner)
        let old = try XCTUnwrap(volume.entry(at: ["a"], scope: owner))
        let id = try volume.enqueue("a", to: "other", scope: owner)
        try volume.advance(id, scope: owner, limit: 32)
        try volume.observe(.init(name: "a", bytes: Data([1])), scope: owner)
        try volume.observe(old, scope: owner)
        XCTAssertThrowsError(try volume.finish(id, scope: owner))
        XCTAssertNil(volume.read("other", scope: owner))
        XCTAssertEqual(volume.read("a", scope: owner), content)
    }
}
