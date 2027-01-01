// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
import Security
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class LastReadTests: XCTestCase {
    private let namespace = UUID()
    private lazy var store = DeviceKeychain(profileNamespace: namespace)

    private func saved(_ host: String = "dashboard", name: String = "Office") async throws -> ServerAccess {
        let session = ServerAccess(store: store)
        session.select(try ServerEndpoint("https://" + host + ".invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "synthetic"
        await session.read(.save(name))?.value
        XCTAssertTrue(session.stored)
        return session
    }

    private func clean() async throws {
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    private func read(_ target: ReadingTarget) async throws -> LastRead {
        let result = try await store.lastRead(target, now: Date())
        return try XCTUnwrap(result)
    }

    private func recordCount() -> Int {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.github.phil1998n.raidboard.ios.local.profiles.v1." + namespace.uuidString + ".lastRead",
            kSecAttrSynchronizable as String: false,
            kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return 0 }
        XCTAssertEqual(status, errSecSuccess)
        guard let rows = result as? [[String: Any]] else { XCTFail(); return -1 }
        for row in rows {
            XCTAssertEqual(row[kSecAttrAccessible as String] as? String, kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
            XCTAssertNil(row[kSecAttrGeneric as String])
        }
        return rows.count
    }

    func testReopenedSummaryContainsOnlyNumericReadingsAndOpaqueBindings() async throws {
        let session = try await saved()
        let server = try XCTUnwrap(session.selected)
        let target = try ReadingTarget(server)
        session.reset()
        let reopened = DeviceKeychain(profileNamespace: namespace)
        let result = try await reopened.lastRead(target, now: Date())
        let record = try XCTUnwrap(result)
        XCTAssertEqual(recordCount(), 1)
        XCTAssertEqual(record.free, 3_000_000_000_000)
        XCTAssertEqual(record.capacity, 4_000_000_000_000)
        XCTAssertEqual(record.cpu, 37.5)
        XCTAssertEqual(record.temperature, 51)
        XCTAssertEqual(record.interfaces, 1)
        XCTAssertEqual(record.shares, 1)
        XCTAssertEqual(record.battery, 82)
        XCTAssertEqual(record.containers?.running, 1)
        XCTAssertEqual(record.machines?.total, 1)
        let data = try record.encoded()
        XCTAssertLessThan(data.count, 2048)
        let raw = String(decoding: data, as: UTF8.self)
        for text in ["Office", "dashboard.invalid", "synthetic", "Test Lab", "Lab North", "notes",
                     "192.0.2.10", "media", "disk3", "Lab Guest", "Lab UPS", "info:lab", "Array alert",
                     "Laboratory event", "notifications", "permissions", "roles", "logs", server.fingerprint] {
            XCTAssertFalse(raw.contains(text), text)
        }
        XCTAssertNil(session.value)
        XCTAssertNil(session.verified)
        XCTAssertNil(session.read(.saved))
        try await clean()
        XCTAssertEqual(recordCount(), 0)
    }

    func testCorruptionFutureDatesUnknownFieldsAndInvalidMeasurementsAreRejected() async throws {
        let access = try await saved()
        let target = try ReadingTarget(XCTUnwrap(access.selected))
        let record = try await read(target)
        let data = try record.encoded()
        let past = record.captured.addingTimeInterval(-1)
        XCTAssertNil(LastRead.decode(data, for: target, now: past))
        let later = record.captured.addingTimeInterval(86400 * 45)
        XCTAssertEqual(LastRead.decode(data, for: target, now: later), record)
        for broken in [Data(), Data(data.dropLast()), Data(repeating: 65, count: 2049)] {
            XCTAssertNil(LastRead.decode(broken, for: target, now: later))
        }
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for (key, bad) in [("schema", 77 as Any), ("free", -1), ("used", Int64.max), ("cpu", 101),
                           ("battery", -2), ("temperature", 182), ("shares", -1), ("interfaces", 999),
                           ("containers", ["running": 2, "total": 1]), ("extra", "synthetic")] {
            var broken = fields
            broken[key] = bad
            let bytes = try JSONSerialization.data(withJSONObject: broken, options: .sortedKeys)
            XCTAssertNil(LastRead.decode(bytes, for: target, now: later), key)
        }
        let fromFuture = try await store.lastRead(target, now: past)
        XCTAssertNil(fromFuture)
        XCTAssertEqual(recordCount(), 0)
        try await clean()
    }

    func testProfileAddressAndRevisionSubstitutionAndDeletionAreRejected() async throws {
        let access = try await saved("lab")
        let first = try XCTUnwrap(access.selected)
        let obsolete = try ReadingTarget(first)
        let previous = try await read(obsolete)
        try access.prepareAlternate(first, target: ServerEndpoint("https://vpn.invalid"))
        await access.check(SimulatorServer.probe)?.value
        access.key = "remote-test"
        await access.read(.attach)?.value
        let paired = try XCTUnwrap(access.selected)
        let primary = try ReadingTarget(paired)
        let other = try ReadingTarget(paired, alternate: true)
        let otherRead = try await read(other)
        XCTAssertEqual(otherRead.free, 1_000_000_000_000)
        let empty = try await store.lastRead(primary, now: Date())
        XCTAssertNil(empty)
        XCTAssertNil(LastRead.decode(try previous.encoded(), for: primary, now: Date()))
        XCTAssertNil(LastRead.decode(try otherRead.encoded(), for: primary, now: Date()))
        try access.choose(paired)
        await access.check(SimulatorServer.probe)?.value
        await access.read(.saved)?.value
        let updated = try await read(primary)
        XCTAssertEqual(updated.free, 2_000_000_000_000)
        XCTAssertEqual(recordCount(), 2)
        do { try await store.keep(previous, for: obsolete, valid: { true }); XCTFail() }
        catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        let secondSession = try await saved("lab", name: "Other")
        let unrelated = try ReadingTarget(XCTUnwrap(secondSession.selected))
        XCTAssertNil(LastRead.decode(try updated.encoded(), for: unrelated, now: Date()))
        do { try await store.keep(updated, for: unrelated, valid: { true }); XCTFail() }
        catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        let changed = try await store.rename(paired, to: "New name")
        XCTAssertEqual(recordCount(), 1)
        let renamed = try await store.lastRead(ReadingTarget(changed), now: Date())
        XCTAssertNil(renamed)
        try await store.removeProfile(changed)
        do { try await store.keep(otherRead, for: other, valid: { true }); XCTFail() }
        catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        try await clean()
        XCTAssertEqual(recordCount(), 0)
    }

    func testCancelledLateWriteAndOldRemovalCannotReplaceCurrentReading() async throws {
        let access = try await saved("refresh")
        let target = try ReadingTarget(XCTUnwrap(access.selected))
        let first = try await read(target)
        await access.refresh(try XCTUnwrap(access.path), probe: SimulatorServer.refreshProbe)?.value
        let latest = try await read(target)
        XCTAssertEqual(first.free, 2_000_000_000_000)
        XCTAssertEqual(first.machines?.total, 1)
        XCTAssertEqual(latest.free, 1_000_000_000_000)
        XCTAssertNil(latest.machines)
        do { try await store.keep(first, for: target, valid: { true }); XCTFail() }
        catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        do { try await store.removeLastRead(target, matching: first); XCTFail() }
        catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        let present = try await read(target)
        XCTAssertEqual(present, latest)
        try await store.removeLastRead(target, matching: latest)
        do { try await store.keep(latest, for: target, valid: { false }); XCTFail() }
        catch is CancellationError {}
        let work = Task { try await store.keep(latest, for: target, valid: { true }) }
        work.cancel()
        do { try await work.value; XCTFail() } catch is CancellationError {}
        XCTAssertEqual(recordCount(), 0)
        let key = try await store.secret(for: target.server)
        XCTAssertEqual(key, Data("synthetic".utf8))
        try await clean()
    }

    func testPollingKeepsTransientFailureTimeAndClearsRevokedGrants() async throws {
        let session = try await saved("refresh")
        let path = try XCTUnwrap(session.path)
        let target = try ReadingTarget(XCTUnwrap(session.selected))
        let first = try await read(target)
        await session.startUpdates(path) { _, _ in throw ReadFailure.unavailable }?.value
        let stillFirst = try await read(target)
        XCTAssertEqual(first, stillFirst)
        session.stopUpdates(try XCTUnwrap(session.updatesID))
        await session.startUpdates(path, probe: SimulatorServer.refreshProbe)?.value
        let reduced = try await read(target)
        XCTAssertNil(reduced.machines)
        XCTAssertEqual(reduced.free, 1_000_000_000_000)
        session.stopUpdates(try XCTUnwrap(session.updatesID))
        await session.startUpdates(path) { endpoint, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(endpoint, expected: nil) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { _ in throw ReadFailure.denied }))
        }?.value
        XCTAssertEqual(session.failure, .denied)
        XCTAssertNil(session.value)
        XCTAssertEqual(recordCount(), 0)
        try await clean()
    }

    func testGuestDemoAndFailedSavesDoNotCreateRecordsOrReadSecrets() async throws {
        let session = ServerAccess(store: store)
        _ = try await DemoReader().read()
        session.select(try ServerEndpoint("https://dashboard.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "synthetic"
        await session.read()?.value
        XCTAssertNotNil(session.value)
        XCTAssertNil(session.selected)
        session.select(try ServerEndpoint("https://denied.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "synthetic"
        await session.read(.save("Fail"))?.value
        XCTAssertNil(session.value)
        XCTAssertEqual(recordCount(), 0)
        let empty = try await store.profiles()
        XCTAssertTrue(empty.isEmpty)
    }

    func testDamagedSummaryIsDiscardedWithoutAffectingKeyOrProfile() async throws {
        let session = try await saved()
        let target = try ReadingTarget(XCTUnwrap(session.selected))
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.github.phil1998n.raidboard.ios.local.profiles.v1." + namespace.uuidString + ".lastRead",
            kSecAttrAccount as String: target.server.id.uuidString + ".first",
            kSecAttrSynchronizable as String: false
        ]
        let invalid = [kSecValueData as String: Data("{broken".utf8)]
        XCTAssertEqual(SecItemUpdate(query as CFDictionary, invalid as CFDictionary), errSecSuccess)
        let missing = try await store.lastRead(target, now: Date())
        XCTAssertNil(missing)
        XCTAssertEqual(recordCount(), 0)
        let key = try await store.secret(for: target.server)
        XCTAssertEqual(key, Data("synthetic".utf8))
        await session.refresh(try XCTUnwrap(session.path), probe: SimulatorServer.probe)?.value
        XCTAssertEqual(recordCount(), 1)
        try await clean()
    }

    func testFirstSystemFailureDoesNotDiscardConfirmedArrayAndServices() async throws {
        let session = ServerAccess(store: store, automaticEnrollment: true)
        session.select(try ServerEndpoint("https://lab.invalid"))
        await session.check { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                if body.contains("System") { throw ReadFailure.unavailable }
                return try await channel.transfer(request)
            }))
        }?.value
        session.key = "synthetic"
        await session.submit()?.value
        XCTAssertTrue(session.stale)
        let target = try ReadingTarget(XCTUnwrap(session.selected))
        let summary = try await read(target)
        XCTAssertNil(summary.cpu)
        XCTAssertEqual(summary.free, 2_000_000_000_000)
        XCTAssertEqual(summary.machines?.total, 1)
        try await clean()
    }

    func testPartialPollingFailureCannotKeepRevokedVMCount() async throws {
        let session = try await saved("refresh")
        let path = try XCTUnwrap(session.path)
        let gate = ReadNumber()
        await session.startUpdates(path) { target, _ in
            if await gate.initial() { return try await SimulatorServer.probe(target, expected: nil) }
            guard case .ready(let channel) = try await SimulatorServer.refreshProbe(target, expected: nil) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                if body.contains("System") { throw ReadFailure.unavailable }
                return try await channel.transfer(request)
            }))
        }?.value
        XCTAssertEqual(recordCount(), 1)
        await session.refresh(path, probe: SimulatorServer.probe)?.value
        XCTAssertTrue(session.stale)
        XCTAssertEqual(session.value?.canReadVMs, false)
        let target = try ReadingTarget(XCTUnwrap(session.selected))
        let summary = try await read(target)
        XCTAssertNil(summary.machines)
        XCTAssertEqual(summary.free, 1_000_000_000_000)
        XCTAssertEqual(summary.cpu, 12.5)
        XCTAssertLessThan(summary.earliest, summary.captured)
        session.reset()
        try await clean()
    }

    func testManualDeniedReadAndCertificateChangeInvalidateTheSavedSummary() async throws {
        for failure in [ReadFailure.denied, .certificateChanged] {
            let session = try await saved("lab")
            let server = try XCTUnwrap(session.selected)
            try session.choose(server)
            await session.check { target, _ in
                guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                    throw ReadFailure.invalid
                }
                let leaf = failure == .certificateChanged ? ServerCertificate(endpoint: target,
                    fingerprint: Array(repeating: "AA", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
                    : channel.certificate
                return .ready(VerifiedServer(certificate: leaf, transfer: { _ in throw ReadFailure.denied }))
            }?.value
            if failure == .denied { await session.read(.saved)?.value }
            XCTAssertEqual(session.failure, failure)
            XCTAssertNil(session.value)
            XCTAssertEqual(recordCount(), 0)
            let current = try await store.profiles()
            XCTAssertEqual(current, [server])
            try await clean()
        }
    }

    func testLockedStoreAndDismissedLookupCannotPublishAnOldReading() async throws {
        let access = try await saved()
        let target = try ReadingTarget(XCTUnwrap(access.selected))
        let record = try await read(target)
        let source = DelayedArchive(record)
        let screen = ReadingPreview(target)
        await screen.load(source)
        XCTAssertNil(screen.record)
        XCTAssertEqual(screen.issue, .locked)
        let pending = Task { await screen.load(source) }
        await source.waitForLookup()
        screen.close()
        await source.release()
        await pending.value
        XCTAssertNil(screen.record)
        XCTAssertNil(screen.issue)
        XCTAssertFalse(screen.loading)
        try await clean()
    }

    func testSwitchWhileReadingCannotPopulatePreviewOrOverwriteAnotherProfile() async throws {
        let access = try await saved("lab")
        let first = try ReadingTarget(XCTUnwrap(access.selected))
        let original = try await read(first)
        let otherAccess = try await saved("lab", name: "Other")
        let other = try ReadingTarget(XCTUnwrap(otherAccess.selected))
        let otherValue = try await read(other)
        let gate = DelayedArchive(original)
        try access.choose(first.server)
        await access.check { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                await gate.pause()
                return try await channel.transfer(request)
            }))
        }?.value
        let task = try XCTUnwrap(access.read(.saved))
        await gate.waitForLookup()
        try access.choose(other.server)
        await gate.release()
        await task.value
        XCTAssertNil(access.value)
        XCTAssertEqual(access.selected, other.server)
        let one = try await read(first)
        let two = try await read(other)
        XCTAssertEqual(one, original)
        XCTAssertEqual(two, otherValue)
        try await clean()
    }
}

private actor ReadNumber {
    private var first = true
    func initial() -> Bool { defer { first = false }; return first }
}

private actor DelayedArchive: ReadingArchive {
    let record: LastRead
    private var locked = true
    private var gate: CheckedContinuation<Void, Never>?
    init(_ record: LastRead) { self.record = record }
    func lastRead(_ target: ReadingTarget, now: Date) async throws -> LastRead? {
        if locked { locked = false; throw VaultError.locked }
        await pause()
        return record
    }
    func pause() async { await withCheckedContinuation { gate = $0 } }
    func release() { gate?.resume(); gate = nil }
    func waitForLookup() async {
        for _ in 0..<500 {
            if gate != nil { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("No pending lookup")
    }
    func keep(_ record: LastRead, for target: ReadingTarget, valid: @Sendable () -> Bool) throws { XCTFail() }
    func removeLastRead(_ target: ReadingTarget, matching item: LastRead?) throws { XCTFail() }
}
#endif
