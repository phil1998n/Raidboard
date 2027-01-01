// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

@MainActor
final class PlatformBridgeTests: XCTestCase {
    let source = UUID()
    private func packet(_ ref: String = "fixture-ref", id: String = "42", level: String = "warning") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["v":1, "id":id, "time":100, "ref":ref, "level":level,
            "subject":"Disk\n2\u{202e}", "text":"private text", "link":"https://other.invalid", "action":"shutdown"])
    }

    func testForeignRefsAndReplayAreDroppedEvenAfterReload() throws {
        var box = AlertInbox(revision: source)
        XCTAssertNil(box.receive(try packet("other"), revision: source, reference: "fixture-ref", minimum: .normal, now: 101))
        XCTAssertNil(box.receive(try packet(), revision: UUID(), reference: "fixture-ref", minimum: .normal, now: 101))
        let first = box.receive(try packet(), revision: source, reference: "fixture-ref", minimum: .warning, now: 101)
        XCTAssertEqual(first?.subject, "Disk2")
        let bytes = try JSONEncoder().encode(box)
        let raw = String(decoding: bytes, as: UTF8.self)
        for text in ["private text", "other.invalid", "shutdown", "fixture-ref"] { XCTAssertFalse(raw.contains(text)) }
        var restored = try JSONDecoder().decode(AlertInbox.self, from: bytes)
        XCTAssertNil(restored.receive(try packet(), revision: source, reference: "fixture-ref", minimum: .normal, now: 110))
        XCTAssertNil(restored.receive(try packet(id: "43",level: "normal"), revision: source,
                                      reference: "fixture-ref", minimum: .warning, now: 110))
        XCTAssertNil(restored.receive(Data(repeating: 1, count: 17000), revision: source,
                                      reference: "fixture-ref", minimum: .normal, now: 110))
    }

    func testOfflineOnlyAfterTwoFailuresAtHomeAndRecoveryOnce() {
        var box = AlertInbox(revision: source)
        XCTAssertNil(box.monitor(.unreachable, revision: source, atHome: false))
        XCTAssertNil(box.monitor(.unreachable, revision: source, atHome: true))
        XCTAssertEqual(box.monitor(.unreachable, revision: source, atHome: true), .offline)
        XCTAssertNil(box.monitor(.unreachable, revision: source, atHome: true))
        XCTAssertEqual(box.monitor(.success, revision: source, atHome: false), .online)
        XCTAssertNil(box.monitor(.success, revision: source, atHome: true))
        XCTAssertEqual(box.monitor(.accessProblem, revision: source, atHome: true), .checkAccess)
        XCTAssertNil(box.monitor(.accessProblem, revision: source, atHome: true))
    }

    func testWidgetRejectsOldOrWrongProfileAndDeletesOnLock() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = WidgetArchive(directory: directory)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let value = RaidWidgetValue(source: source, measured: now, cpu: 73, freeBytes: 120,
                                    runningContainers: 2, runningMachines: nil)
        let other = try await archive.select(UUID())
        let issued = try await archive.select(source)
        let lease = try XCTUnwrap(issued)
        try await archive.publish(value, for: lease, now: now)
        let entries = await archive.entries(for: lease, now: now)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.first?.value, value)
        XCTAssertNil(entries.last?.value)
        let foreign = await archive.entries(for: other, now: now)
        XCTAssertNil(foreign.first?.value)
        let old = await archive.entries(for: lease, now: now.addingTimeInterval(900))
        XCTAssertNil(old.first?.value)
        try await archive.select(nil)
        try await archive.select(nil)
        let after = await archive.entries(for: lease, now: now)
        XCTAssertNil(after.first?.value)
    }
}
