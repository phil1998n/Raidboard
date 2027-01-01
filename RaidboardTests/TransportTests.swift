// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class TransportTests: XCTestCase {
    @MainActor func testSwitchCancelsPreviousTransferBeforeItCanReadPermissions() async {
        let trace = Trace(stop: .identity, fault: .sleep)
        let store = OverviewStore(reader: DemoReader(send: { try await trace.receive($0) }))
        let pending = Task { [id = store.sessionID] in await store.reload(for: id) }
        await trace.waitFor(.identity)
        store.switchTo(DemoReader(profile: .studio))
        await store.reload(for: store.sessionID)
        await pending.value
        await trace.assertCancelled()
        let operations = await trace.requests.map(\.operation)
        XCTAssertEqual(operations, [.identity])
        guard case .ready(let value) = store.phase else { return XCTFail() }
        XCTAssertEqual(value.name, "Demo-Studio")
    }

    func testTimeoutReturnsBeforeAnUncooperativeReply() async {
        let start = ContinuousClock.now
        let reader = DemoReader(timeout: .milliseconds(50), send: { request in
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(900)) {
                    continuation.resume()
                }
            }
            return try request.bundled()
        })
        await expectFailure(reader, .unavailable)
        XCTAssertLessThan(start.duration(to: .now), .milliseconds(650))
    }

    func testExactLimitAndOneExtraByteThroughTransfer() async throws {
        for extra in [0, 1] {
            let reader = DemoReader(send: { request in
                let base = try request.bundled()
                guard request.operation == .array else { return base }
                return base + Data(repeating: 32, count: 1_048_576 - base.count + extra)
            })
            if extra == 0 {
                let value = try await reader.read()
                XCTAssertEqual(value.disks.count, 5)
            } else {
                await expectFailure(reader, .invalid)
            }
        }
    }

    @MainActor func testSwitchWhileReadingInboxDoesNotStartArchive() async {
        let trace = Trace(stop: .unread, fault: .sleep)
        let store = OverviewStore(reader: DemoReader(send: { try await trace.receive($0) }))
        let pending = Task { [id = store.sessionID] in await store.reload(for: id) }
        await trace.waitFor(.unread)
        store.switchTo(DemoReader(profile: .studio))
        await pending.value
        await trace.assertCancelled()
        let operations = await trace.requests.map(\.operation)
        XCTAssertEqual(operations.last, .unread)
        XCTAssertFalse(operations.contains(.archive))
        XCTAssertEqual(store.phase, .loading)
    }

    @MainActor func testClosingStopsRetryAndRefusesLateRefresh() async {
        let trace = Trace(stop: .identity, fault: .sleep)
        let store = OverviewStore(reader: DemoReader(send: { try await trace.receive($0) }))
        store.simulateFailure()
        let pending = Task { [id = store.sessionID] in await store.reload(for: id) }
        await trace.waitFor(.identity)
        store.close()
        await pending.value
        await store.reload(for: store.sessionID)
        await trace.assertCancelled()
        let operations = await trace.requests.map(\.operation)
        XCTAssertEqual(operations, [.identity])
        XCTAssertEqual(store.phase, .loading)
    }

    @MainActor func testSwitchWhileReadingForecastCancelsAndDropsPreviousMetrics() async {
        let trace = Trace(stop: .history, fault: .sleep)
        let store = OverviewStore(reader: DemoReader(send: { try await trace.receive($0) }))
        let pending = Task { [id = store.sessionID] in await store.reload(for: id) }
        await trace.waitFor(.history)
        store.switchTo(DemoReader(profile: .studio))
        await store.reload(for: store.sessionID)
        await pending.value
        await trace.assertCancelled()
        guard case .ready(let next) = store.phase else { return XCTFail() }
        XCTAssertEqual(next.name, "Demo-Studio")
    }

    func testOnlyLongHistoryAfterValidPluginAndLogPermission() async throws {
        for stop in [ReadOperation.plugins, .pluginStatus, .history] {
            let trace = Trace(stop: stop, fault: .denied)
            let result = try await DemoReader(send: { try await trace.receive($0) }).read()
            let calls = await trace.requests.map(\.operation)
            XCTAssertEqual(result.warnings.map(\.name), ["disk3"])
            XCTAssertEqual(calls.last, stop)
            XCTAssertFalse(calls.contains(.historyDay) || calls.contains(.historyWeek))
        }
        let trace = Trace()
        let me = String(decoding: try DemoReader().bytes(.me), as: UTF8.self)
        let denied = me.replacingOccurrences(of: "LOGS", with: "OTHER")
        _ = try await DemoReader(overrides: [.me: Data(denied.utf8)], send: { try await trace.receive($0) }).read()
        let calls = await trace.requests.map(\.operation)
        XCTAssertTrue(Set(calls).isDisjoint(with: [.plugins, .pluginStatus, .history]))
    }

    func testStudioDoesNotRequestRestrictedOrUnsupportedFields() async throws {
        let trace = Trace()
        let studio = DemoReader(profile: .studio, send: { try await trace.receive($0) })
        let overview = try await studio.read()
        let requests = await trace.requests
        XCTAssertEqual(requests.map(\.operation), [.identity, .me, .system, .array])
        XCTAssertTrue(requests.allSatisfy { $0.profile == .studio })
        XCTAssertEqual(overview.unread, .unavailable(.denied))
    }

    func testDeniedStopsBeforeAnyMetrics() async {
        let trace = Trace(stop: .me, fault: .denied)
        await expectFailure(DemoReader(send: { try await trace.receive($0) }), .denied)
        let operations = await trace.requests.map(\.operation)
        XCTAssertEqual(operations, [.identity, .me])
    }

    func testMandatoryTimeoutCancelsTransfer() async {
        let trace = Trace(stop: .identity, fault: .sleep)
        await expectFailure(DemoReader(timeout: .milliseconds(150), send: { try await trace.receive($0) }), .unavailable)
        await trace.assertCancelled()
        let operations = await trace.requests.map(\.operation)
        XCTAssertEqual(operations, [.identity])
    }

    func testCancellationInOptionalOperationStopsRemainingRequests() async {
        let trace = Trace(stop: .temperatures, fault: .cancel)
        do {
            _ = try await DemoReader(send: { try await trace.receive($0) }).read()
            XCTFail("Published a cancelled snapshot")
        } catch { XCTAssertTrue(error is CancellationError) }
        let operations = await trace.requests.map(\.operation)
        XCTAssertEqual(operations, [.identity, .me, .system, .array, .temperatures])
    }

    func testLocalFailureIsSanitizedAndIsolated() async throws {
        let trace = Trace(stop: .unread, fault: .privateText)
        let result = try await DemoReader(send: { try await trace.receive($0) }).read()
        XCTAssertEqual(result.unread, .unavailable(.unavailable))
        XCTAssertEqual(result.archived.items?.first?.id, "n3")
        XCTAssertEqual(result.warnings.map(\.name), ["disk3"])
        XCTAssertFalse(String(describing: result).contains("PRIVATE"))
    }

    private func expectFailure(_ reader: DemoReader, _ expected: ReadFailure) async {
        do {
            _ = try await reader.read()
            XCTFail("Unexpected success")
        } catch { XCTAssertEqual(error as? ReadFailure, expected) }
    }
}

private actor Trace {
    enum Fault { case denied, sleep, cancel, privateText }
    let stop: ReadOperation?
    let fault: Fault?
    var requests: [SampleRequest] = []
    var cancelled = false

    init(stop: ReadOperation? = nil, fault: Fault? = nil) {
        self.stop = stop
        self.fault = fault
    }

    func waitFor(_ operation: ReadOperation) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !requests.contains(where: { $0.operation == operation }) {
            guard ContinuousClock.now < deadline else { return XCTFail("Did not reach \(operation)") }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func assertCancelled() async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while !cancelled && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(cancelled)
    }

    func receive(_ request: SampleRequest) async throws -> Data {
        requests.append(request)
        if request.operation == stop {
            switch fault {
            case .denied: return Data(#"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#.utf8)
            case .cancel: throw CancellationError()
            case .sleep:
                do { try await Task.sleep(for: .seconds(3)) }
                catch { cancelled = true; throw error }
            case .privateText: throw NSError(domain: "PRIVATE", code: 9)
            case nil: break
            }
        }
        return try request.bundled()
    }
}
