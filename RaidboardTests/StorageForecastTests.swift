// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

final class StorageForecastTests: XCTestCase {
    private func change(_ operation: ReadOperation, _ original: String, _ replacement: String) throws -> DemoReader {
        let raw = String(decoding: try DemoReader().bytes(operation), as: UTF8.self)
        let edited = raw.replacingOccurrences(of: original, with: replacement)
        XCTAssertNotEqual(raw, edited)
        return DemoReader(overrides: [operation: Data(edited.utf8)])
    }

    func testDemoUsesLatestDailyMedianAndOrdersByUrgency() async throws {
        let tower = try await DemoReader().read()
        XCTAssertEqual(tower.forecasts.map(\.id), ["cache", "array"])
        let first = try XCTUnwrap(tower.forecasts.first)
        let last = try XCTUnwrap(tower.forecasts.last)
        XCTAssertTrue(first.urgent)
        XCTAssertEqual(first.horizon, .weeks(3))
        XCTAssertEqual(first.usedPercent.rounded(), 82)
        XCTAssertFalse(last.urgent)
        XCTAssertEqual(last.horizon, .months(3))
        XCTAssertEqual(last.usedPercent.rounded(), 62)
        XCTAssertEqual(try DemoReader().plugin().forecasts, tower.forecasts)
        let studio = try await DemoReader(profile: .studio).read()
        XCTAssertTrue(studio.forecasts.isEmpty)
    }

    func testDurationBoundariesAndRounding() {
        for (days, expected) in [(0.0, StorageForecast.Horizon.soon), (6.99, .soon), (7, .weeks(1)),
                                 (10.5, .weeks(2)), (59.49, .weeks(8)), (59.5, .months(2)), (365, .months(12))] {
            let item = StorageForecast(id: "array", days: days, usedPercent: 90)
            XCTAssertEqual(item.horizon, expected)
            XCTAssertEqual(item.urgent, days < 30)
        }
    }

    func testOptionalFailuresAreIsolatedAndNeverBorrowShortSeries() async throws {
        for source in [
            try change(.history, "1793793600", "1693793600"),
            try change(.history, "tower", "studio"),
            try change(.plugins, "raidboard.plg", "absent.plg"),
            try change(.pluginStatus, "1798621200", "0"),
            try change(.pluginStatus, #"\"history\":{\"state\":\"ok\""#, #"\"history\":{\"state\":\"off\""#),
            try change(.me, "LOGS", "OTHER"),
            try change(.array, "STARTED", "STOPPED"),
            DemoReader(overrides: [.history: Data()])
        ] {
            let value = try await source.read()
            XCTAssertTrue(value.forecasts.isEmpty)
            XCTAssertEqual(value.warnings.map(\.name), ["disk3"])
        }
        let noDocker = try await change(.me, "DOCKER", "OTHER").read()
        XCTAssertEqual(noDocker.forecasts.count, 2)
        XCTAssertFalse(noDocker.canReadLogs)
    }

    func testMissingAmbiguousAndInconsistentPoolCannotHideArray() async throws {
        for source in [
            try change(.array, #""name": "cache""#, #""name": "fast""#),
            try change(.pluginStatus, "2000000000000", "2000000001024"),
            try change(.pluginStatus, "1640000000000", "1600000000000"),
            try change(.pluginStatus, #"\"pools\":["#, #"\"pools\":[{\"name\":\"cache\",\"state\":\"OFFLINE\"},"#),
            try change(.pluginStatus, #"\"zfs\":{\"state\":\"ok\""#, #"\"zfs\":{\"state\":\"off\""#),
            try change(.history, "use:cache", "use:deleted")
        ] {
            let value = try await source.read()
            XCTAssertEqual(value.forecasts.map(\.id), ["array"])
            XCTAssertEqual(try source.plugin().forecasts, value.forecasts)
        }
        let changed = try await change(.array, "58593750000", "68593750000").read()
        XCTAssertEqual(changed.forecasts.map(\.id), ["cache"])
    }

    func testFreshGridWithSparseOrOldMeasurements() async throws {
        let reader = DemoReader()
        let history = try XCTUnwrap(reader.plugin().history)
        let array: ArrayReply = try reader.response(.array)
        let samples = try XCTUnwrap(history.series["use:array"])
        for keep in [0..<424, 400..<448, 0..<0] {
            let sparse = PluginHistory(schema: 1, step: history.step, start: history.start,
                series: ["use:array": samples.indices.map { keep.contains($0) ? samples[$0] : nil }])
            XCTAssertTrue(HistoryPeriod.weeks.accepts(sparse, at: DemoReader.referenceTime))
            XCTAssertTrue(sparse.forecasts(at: DemoReader.referenceTime, storage: array.array, pools: []).isEmpty)
        }
    }

    @MainActor func testRevocationDuringLateHistoryInvalidatesOnlyAffectedStorage() async throws {
        let sample = PendingForecast()
        let store = OverviewStore(reader: DemoReader(send: { try await sample.load($0) }))
        let session = store.sessionID
        await store.reload(for: session)
        guard case .ready(let first) = store.phase else { return XCTFail() }
        XCTAssertEqual(first.forecasts.count, 2)
        let previous = store.storageRevision
        await sample.delay()
        let pending = Task { await store.reload(for: session) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while await !sample.waiting && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let reached = await sample.waiting
        XCTAssertTrue(reached)
        await sample.revoke()
        await store.reload(for: session)
        await sample.finish()
        await pending.value
        guard case .ready(let next) = store.phase else { return XCTFail() }
        XCTAssertEqual(first.disks, next.disks)
        XCTAssertTrue(next.forecasts.isEmpty)
        XCTAssertNotEqual(store.storageRevision, previous)
        let count = await sample.reads
        XCTAssertEqual(count, 2)
    }
}

private actor PendingForecast {
    private var hold = false
    private var revoked = false
    private var reply: CheckedContinuation<Void, Never>?
    private(set) var reads = 0
    var waiting: Bool { reply != nil }
    func delay() { hold = true }
    func revoke() { revoked = true }
    func finish() { reply?.resume(); reply = nil }

    func load(_ request: SampleRequest) async throws -> Data {
        let data = try request.bundled()
        if request.operation == .me, revoked {
            return Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "LOGS", with: "OTHER").utf8)
        }
        if request.operation == .history {
            reads += 1
            if hold && !revoked { await withCheckedContinuation { reply = $0 } }
        }
        return data
    }
}
