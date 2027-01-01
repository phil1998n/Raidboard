// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class WidgetLeaseTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func sample(_ host: String) async throws -> (ReadingTarget, LastRead) {
        let endpoint = try ServerEndpoint("https://" + host + ".invalid")
        let cert = ServerCertificate(endpoint: endpoint,
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let saved = try SavedServer(name: "Private Profile", certificate: cert, identity: .init(id: "info:local", hostname: "Test Lab"))
        let target = try ReadingTarget(saved)
        let reader = try ServerReader(endpoint: endpoint, key: Data("synthetic".utf8),
                                      expected: saved.identity, send: SimulatorServer.reply)
        let snap = try await reader.snapshot()
        return (target, try XCTUnwrap(LastRead(snap, for: target, captured: now)))
    }

    private func folder() throws -> URL {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        return path
    }

    private func select(_ target: ReadingTarget, in archive: WidgetArchive) async throws -> WidgetArchive.Lease {
        let value = try await archive.changeVisibility(.selected(target.server.revision), reload: {})
        return try XCTUnwrap(value)
    }

    func testLateSuccessAndFailureFromACannotOverwriteOrClearB() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = WidgetArchive(directory: directory)
        let oldWriter = WidgetArchive(directory: directory)
        let (a, late) = try await sample("lab")
        let (b, selected) = try await sample("other")
        let old = try await select(a, in: oldWriter)
        let current = try await select(b, in: archive)
        try await archive.refresh(selected, for: b, lease: current, now: now, reload: {})
        for input in [late, nil] {
            try await oldWriter.refresh(input, for: a, lease: old, now: now, reload: { XCTFail("stale reload") })
            let entries = await archive.entries(for: current, now: now)
            XCTAssertEqual(entries.first?.value?.source, b.server.revision)
            XCTAssertEqual(entries.first?.value?.cpu, 13)
        }
        let absent = await archive.entries(for: nil, now: now)
        XCTAssertNil(absent.first?.value)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let text = try String(contentsOf: file, encoding: .utf8)
        for word in ["synthetic", ".invalid", "Private Profile", "Test Lab", "info:local", "http", "alert", "title"] {
            XCTAssertFalse(text.contains(word))
        }
    }

    func testLockRemovalAndDemoDoNotLetAReappear() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = WidgetArchive(directory: directory)
        let (a, late) = try await sample("lab")
        for reason in [WidgetArchive.Visibility.locked, .removed, .demo, .disabled] {
            let lease = try await select(a, in: archive)
            try await archive.refresh(late, for: a, lease: lease, now: now, reload: {})
            let active = await archive.entries(for: lease, now: now)
            XCTAssertNotNil(active.first?.value)
            let none = try await archive.changeVisibility(reason, reload: {})
            XCTAssertNil(none)
            try await archive.refresh(late, for: a, lease: lease, now: now, reload: { XCTFail("stale reload") })
            for selection in [lease, nil] {
                let entries = await archive.entries(for: selection, now: now)
                XCTAssertNil(entries.first?.value)
            }
        }
    }

    func testReopeningSameRevisionNeverRestoresAnOldCompletion() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = WidgetArchive(directory: directory)
        let (a, late) = try await sample("lab")
        let old = try await select(a, in: archive)
        try await archive.changeVisibility(.locked, reload: {})
        let next = try await select(a, in: archive)
        XCTAssertNotEqual(old, next)
        try await archive.refresh(late, for: a, lease: old, now: now, reload: { XCTFail() })
        let empty = await archive.entries(for: next, now: now)
        XCTAssertNil(empty.first?.value)
        try await archive.refresh(late, for: a, lease: next, now: now, reload: {})
        try await archive.refresh(nil, for: a, lease: old, now: now, reload: { XCTFail() })
        let valid = await archive.entries(for: next, now: now.addingTimeInterval(899))
        XCTAssertNotNil(valid.first?.value)
        let expired = await archive.entries(for: next, now: now.addingTimeInterval(900))
        XCTAssertNil(expired.first?.value)
    }
}
#endif
