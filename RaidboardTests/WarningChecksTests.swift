// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

private func sample(_ id: String, _ importance: String = "WARNING", _ date: String? = nil) -> Notice {
    Notice(id: id, title: "Hidden title", subject: "Private subject", description: "Private description",
           importance: importance, type: "UNREAD", timestamp: date)
}

private actor WarningFeed {
    var values: [Notice] = []
    var mode: ReadFailure?
    var slow = false
    var calls = 0

    func set(_ rows: [Notice], error: ReadFailure? = nil, slow: Bool = false) {
        values = rows
        mode = error
        self.slow = slow
    }

    func read(_ server: SavedServer) async throws -> [Notice] {
        calls += 1
        if slow { try await Task.sleep(for: .seconds(30)) }
        if let mode { throw mode }
        return values
    }
}

@MainActor
private final class WarningLab {
    let feed = WarningFeed()
    var servers = [SavedServer]()
    var grant: Bool? = true
    var requested = 0
    var delivered = [UUID?]()
    var removed = [UUID]()
    var scheduled = [Bool]()
    var fail = false

    func make(_ defaults: UserDefaults) -> WarningMonitor {
        WarningMonitor(defaults: defaults, services: WarningServices(
            profiles: { self.servers }, read: feed.read,
            permission: { ask in
                if ask { self.requested += 1 }
                return self.grant
            }, send: { server in
                if self.fail { throw ReadFailure.unavailable }
                self.delivered.append(server?.id)
            }, clear: { self.removed.append($0) },
            schedule: { self.scheduled.append($0); return true }))
    }
}

extension ConnectedToolsTests {
    func testWarningDedupeBoundsClocksAndRedaction() async throws {
        let server = try await environment(ChannelFixture([1])).target.server
        var record = WarningRecord(server)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = sample("secret-identifier", "ALERT", "2040-01-01T00:00:00Z")
        XCTAssertFalse(record.accept([old], now: now))
        XCTAssertFalse(record.accept([old,sample("info","INFO"),sample("archive","WARNING","2001-01-01T00:00:00Z")], now: now))
        let new = sample("fresh","ALERT",now.ISO8601Format())
        XCTAssertTrue(record.accept([new,new], now: now))
        XCTAssertFalse(record.accept([old,new], now: now))
        XCTAssertTrue(record.accept([sample("no-date")], now: now))
        XCTAssertFalse(record.accept([], now: now))
        XCTAssertFalse(record.accept([sample("no-date")], now: now))
        let encoded = try JSONEncoder().encode(record)
        for text in ["secret-identifier","Hidden title","Private", "no-date", server.name, server.origin] {
            XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(text))
        }
        for index in 0..<350 { _ = record.accept([sample("id\(index)")], now: now) }
        XCTAssertLessThan(try JSONEncoder().encode(record).count, 17_000)
    }

    func testWatchOptInPermissionRefusalRestartAndForget() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let server = try await environment(ChannelFixture([1])).target.server
        let lab = WarningLab()
        lab.servers = [server]
        lab.grant = false
        let monitor = lab.make(defaults)
        XCTAssertTrue(monitor.records.isEmpty)
        XCTAssertTrue(lab.scheduled.isEmpty)
        await lab.feed.set([sample("old")])
        monitor.watch(server, true)
        try await waitUntil { monitor.records[server.id]?.lastSuccess != nil && lab.scheduled.last == true }
        XCTAssertEqual(lab.requested, 1)
        XCTAssertEqual(monitor.allowed, false)
        XCTAssertTrue(lab.delivered.isEmpty)
        monitor.test()
        try await waitUntil { monitor.tested == false }
        let reopened = lab.make(defaults)
        XCTAssertEqual(reopened.records, monitor.records)
        lab.grant = true
        reopened.refresh()
        try await waitUntil { reopened.allowed == true }
        await lab.feed.set([sample("old"),sample("normal","INFO")])
        _ = await reopened.run()
        XCTAssertTrue(lab.delivered.isEmpty)
        await lab.feed.set([sample("old"),sample("a"),sample("b","ALERT")])
        _ = await reopened.run()
        _ = await reopened.run()
        XCTAssertEqual(lab.delivered, [server.id])
        reopened.watch(server, false)
        try await waitUntil { lab.scheduled.last == false }
        XCTAssertEqual(lab.removed, [server.id])
        XCTAssertTrue(lab.make(defaults).records.isEmpty)
        reopened.test()
        try await waitUntil { reopened.tested == true }
        XCTAssertEqual(lab.delivered, [server.id,nil])
        lab.fail = true
        reopened.test()
        try await waitUntil { reopened.tested == false }
    }

    func testOfflineAndDeniedDoNotAdvanceBaselineOrGenerateNews() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let server = try await environment(ChannelFixture([1])).target.server
        let lab = WarningLab()
        lab.servers = [server]
        let monitor = lab.make(defaults)
        await lab.feed.set([], error: .connectionLost)
        monitor.watch(server, true)
        try await waitUntil { monitor.records[server.id]?.failure == .offline }
        XCTAssertNil(monitor.records[server.id]?.lastSuccess)
        await lab.feed.set([sample("old")])
        _ = await monitor.run()
        let success = try XCTUnwrap(monitor.records[server.id]?.lastSuccess)
        for error in [ReadFailure.denied, .certificateChanged, .identity, .partial, .invalid] {
            await lab.feed.set([], error: error)
            _ = await monitor.run()
            XCTAssertEqual(monitor.records[server.id]?.failure, .access)
            XCTAssertEqual(monitor.records[server.id]?.lastSuccess, success)
        }
        lab.servers = [server.renewed()]
        _ = await monitor.run()
        XCTAssertTrue(monitor.records.isEmpty)
        XCTAssertTrue(lab.delivered.isEmpty)
    }

    func testExpirationAndDisableCancelWithoutLateDelivery() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let server = try await environment(ChannelFixture([1])).target.server
        let lab = WarningLab()
        lab.servers = [server]
        let monitor = lab.make(defaults)
        monitor.watch(server, true)
        try await waitUntil { monitor.records[server.id]?.lastSuccess != nil }
        let original = monitor.records
        await lab.feed.set([sample("new")], slow: true)
        let first = Task { await monitor.run() }
        try await waitUntil { await lab.feed.calls == 2 }
        first.cancel()
        let status = await first.value
        XCTAssertFalse(status)
        XCTAssertEqual(monitor.records, original)
        let second = Task { await monitor.run() }
        try await waitUntil { await lab.feed.calls == 3 }
        monitor.forget(server.id)
        _ = await second.value
        XCTAssertTrue(monitor.records.isEmpty)
        XCTAssertTrue(lab.delivered.isEmpty)
    }
}
