// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerPollingTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())

    private func ready(_ host: String = "lab", saved: Bool = true) async throws -> ServerAccess {
        let session = ServerAccess(store: store)
        session.select(try ServerEndpoint("https://" + host + ".invalid"))
        await session.check(SimulatorServer.probe)?.value
        if let prompt = session.review {
            session.compared = true
            await session.approve(prompt, probe: SimulatorServer.probe)?.value
        }
        session.key = "synthetic"
        await session.read(saved ? .save("Office") : .guest)?.value
        XCTAssertNotNil(session.value)
        return session
    }

    private func clean(_ access: ServerAccess) async throws {
        access.reset()
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    func testCancelledUpdateTaskReleasesBusyStateAndDropsPendingRefresh() async throws {
        let session = try await ready()
        let path = try XCTUnwrap(session.path)
        let log = PollLog()
        let work = try XCTUnwrap(session.startUpdates(path, probe: log.pauseFirst))
        await log.waitForProbe()
        session.refresh(path, probe: SimulatorServer.probe)
        work.cancel()
        await log.release()
        await work.value
        XCTAssertNil(session.updatesID)
        XCTAssertFalse(session.updating)
        let count = await log.calls
        XCTAssertEqual(count, 1)
        XCTAssertNotNil(session.value)
        try await clean(session)
    }

    func testNetworkCounterChangeDoesNotDiscardUnrelatedDetails() async throws {
        let session = try await ready("dashboard")
        let path = try XCTUnwrap(session.path)
        let pages: [DashboardArea: [ServerPage]] = [
            .overview: [.drive("d3")], .storage: [.share("s3")], .containers: [.container("docker:1")],
            .machines: [.machine("vm:1")], .manage: [.network]
        ]
        for (area, path) in pages { session.navigation[area] = path }
        let previous = session.value?.interfaces
        await session.startUpdates(path) { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                let reply = try await channel.transfer(request)
                guard PollLog.operation(request) == "Network" else { return reply }
                let body = String(decoding: reply.data, as: UTF8.self).replacingOccurrences(of: "420000", with: "560000")
                return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
            }))
        }?.value
        XCTAssertNotEqual(previous, session.value?.interfaces)
        for (area, path) in pages { XCTAssertEqual(session.navigation[area], path) }
        try await clean(session)
    }

    func testRenameDuringFailedProbeCannotLeaveOldProfileVisibleForRetry() async throws {
        let session = try await ready()
        let path = try XCTUnwrap(session.path)
        let saved = try XCTUnwrap(session.selected)
        await session.startUpdates(path) { [store] _, _ in
            _ = try await store.rename(saved, to: "Another")
            throw ReadFailure.unavailable
        }?.value
        XCTAssertNil(session.value)
        XCTAssertNil(session.updatesID)
        XCTAssertEqual(session.issue, .changed)
        try await clean(session)
    }

    func testPrivateCertificateAllowsOnlyTheSavedLeafForUnattendedReads() async throws {
        let session = ServerAccess(store: store)
        let target = try ServerEndpoint("https://private.invalid")
        session.select(target)
        await session.check(SimulatorServer.probe)?.value
        let review = try XCTUnwrap(session.review)
        session.compared = true
        await session.approve(review) { _, expected in
            guard let expected else { throw ReadFailure.tls }
            return .ready(VerifiedServer(certificate: expected, transfer: SimulatorServer.reply))
        }?.value
        session.key = "synthetic"
        await session.read(.save("Local"))?.value
        XCTAssertNotNil(session.value)
        XCTAssertEqual(session.selected?.system, false)
        XCTAssertTrue(session.canUpdate)
        let path = try XCTUnwrap(session.path)
        let pin = review.certificate
        let rotation = PollLog()
        await session.startUpdates(path) { target, expected in
            XCTAssertEqual(target, pin.endpoint)
            guard let expected else { return .review(pin) }
            XCTAssertEqual(expected, pin)
            if await rotation.firstApproval() {
                return .ready(VerifiedServer(certificate: pin, transfer: SimulatorServer.reply))
            }
            let changed = ServerCertificate(endpoint: target, fingerprint: String(repeating: "AB:", count: 31) + "AB",
                                            expiry: pin.expiry, system: false)
            return .ready(VerifiedServer(certificate: changed, transfer: { _ in
                XCTFail("Credential sent after pin change")
                throw ReadFailure.invalid
            }))
        }?.value
        XCTAssertNotNil(session.updatesID)
        XCTAssertNotNil(session.value)
        // Manual refresh of a running timer uses the original probe.
        await session.refresh(path, probe: SimulatorServer.probe)?.value
        let checks = await rotation.calls
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(session.failure, .certificateChanged)
        XCTAssertNil(session.value)
        XCTAssertNil(session.updatesID)
        try await clean(session)
    }

    func testIntervalsAtBoundariesAndManualOverride() async throws {
        let intervals: [ServerQuery: Int] = [
            .system: 5, .array: 10, .containers: 10, .containersBasic: 10, .vms: 10, .network: 10,
            .temperatures: 15, .ups: 30, .notifications(archived: false): 30,
            .notifications(archived: true): 60, .shares: 60
        ]
        for (query, seconds) in intervals {
            let period = Duration.seconds(seconds)
            let first = ServerBatch(now: .zero)
            let initial = try await first.load(query) { 1 }
            XCTAssertEqual(initial, 1)
            XCTAssertEqual(first.plan.wait(from: .zero), period)
            let before = ServerBatch(previous: first.plan, now: period - .nanoseconds(1))
            let cached = try await before.load(query) { XCTFail("Early read"); return 0 }
            XCTAssertEqual(cached, 1)
            let exact = ServerBatch(previous: before.plan, now: period)
            let fresh = try await exact.load(query) { 2 }
            XCTAssertEqual(fresh, 2)
            let requested = ServerBatch(previous: exact.plan, now: period, forced: true)
            let override = try await requested.load(query) { 3 }
            XCTAssertEqual(override, 3)
        }
    }

    func testFailuresKeepTheLastGoodSectionAndOnlyDelayItsOwnRetry() async throws {
        let first = ServerBatch(now: .zero)
        _ = try await first.load(.array) { 100 }
        var plan = first.plan
        var now = Duration.seconds(10)
        for seconds in [20, 40, 60, 60, 60, 60] {
            let batch = ServerBatch(previous: plan, now: now)
            let value: Int = try await batch.load(.array) { throw ReadFailure.unavailable }
            plan = batch.plan
            XCTAssertEqual(value, 100)
            XCTAssertTrue(plan.stale)
            XCTAssertEqual(plan.wait(from: now), .seconds(seconds))
            let same = ServerBatch(previous: plan, now: now + .seconds(5))
            let old = try await same.load(.array) { XCTFail("Retry before deadline"); return 0 }
            XCTAssertEqual(old, 100)
            _ = try await same.load(.system) { 20 }
            XCTAssertTrue(same.plan.stale)
            XCTAssertEqual(same.plan.wait(from: now + .seconds(5)), .seconds(5))
            now += .seconds(seconds)
        }
        let recovery = ServerBatch(previous: plan, now: now)
        let updated = try await recovery.load(.array) { 200 }
        XCTAssertEqual(updated, 200)
        XCTAssertFalse(recovery.plan.stale)
        XCTAssertEqual(recovery.plan.wait(from: now), .seconds(10))
    }

    func testFullReaderOnlyRequestsDueSectionsAndAlwaysChecksIdentityAndGrants() async throws {
        let log = PollLog()
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        var plan = ServerPollPlan()
        for (second, operations) in [
            (0, ["Identity", "Me", "System", "Array", "Temperatures", "Containers", "VirtualMachines",
                 "Network", "Ups", "Shares", "NotificationList", "NotificationList"]),
            (5, ["Identity", "Me", "System"]),
            (10, ["Identity", "Me", "System", "Array", "Containers", "VirtualMachines", "Network"]),
            (15, ["Identity", "Me", "System", "Temperatures"])
        ] {
            let batch = ServerBatch(previous: plan, now: .seconds(second))
            let reader = try ServerReader(endpoint: endpoint, key: Data("synthetic".utf8), batch: batch) { request in
                await log.record(request)
                return try await SimulatorServer.reply(request)
            }
            let value = try await reader.read()
            XCTAssertEqual(value.machines.first?.name, "Lab Guest")
            XCTAssertEqual(value.unread.items?.count, 1)
            let requests = await log.take()
            XCTAssertEqual(requests, operations)
            plan = batch.plan
        }
    }

    /// Many servers have neither a UPS daemon nor a running VM service. Unraid
    /// answers both queries with an error. Build 32 then warned forever.
    func testServerWithoutUPSOrVMServiceStaysCurrentOnEveryOtherTab() async throws {
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        for area in DashboardArea.allCases {
            var plan = ServerPollPlan()
            for second in [0, 30, 60] {
                let batch = ServerBatch(previous: plan, now: .seconds(second), area: area, counters: true)
                let reader = try ServerReader(endpoint: endpoint, key: Data("synthetic".utf8), batch: batch) { request in
                    let reply = try await SimulatorServer.reply(request)
                    let body: String
                    switch PollLog.operation(request) {
                    case "Ups": body = #"{"errors":[{"message":"Failed to get UPS data","extensions":{"code":"INTERNAL_SERVER_ERROR"}}],"data":null}"#
                    case "VirtualMachines": body = #"{"errors":[{"message":"VMs are not available","extensions":{"code":"INTERNAL_SERVER_ERROR"}}],"data":{"vms":{"domains":null}}}"#
                    default: return reply
                    }
                    return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
                }
                let value = try await reader.read()
                plan = batch.plan
                XCTAssertNil(value.power)
                XCTAssertFalse(plan.failed(.ups))
                XCTAssertEqual(plan.stale, area == .machines, "\(area)")
                if area == .overview {
                    XCTAssertFalse(value.vmsAvailable)
                    XCTAssertNotNil(value.cpu)
                }
            }
        }
    }

    func testFailedSystemOrArrayStillMarksTheOverview() async throws {
        for query in [ServerQuery.system, .array] {
            let first = ServerBatch(now: .zero, area: .overview)
            _ = try await first.load(query) { 1 }
            XCTAssertFalse(first.plan.stale)
            let next = ServerBatch(previous: first.plan, now: .seconds(20), area: .overview)
            let old: Int = try await next.load(query) { throw ReadFailure.unavailable }
            XCTAssertEqual(old, 1)
            XCTAssertTrue(next.plan.stale)
            XCTAssertNotNil(next.plan.outdated(query))
        }
    }

    func testDeniedSectionsAndRestoredGrantsNeverReplayOldData() async throws {
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        var plan = ServerPollPlan()
        for second in [0, 5, 6, 16, 17] {
            let batch = ServerBatch(previous: plan, now: .seconds(second))
            let reader = try ServerReader(endpoint: endpoint, key: Data("synthetic".utf8), batch: batch) { request in
                let reply = try await SimulatorServer.reply(request)
                let op = PollLog.operation(request)
                if second == 5 && op == "Me" {
                    let me = #"{"data":{"me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]}]}}}"#
                    return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(me.utf8))
                }
                if second == 16 && op == "VirtualMachines" {
                    let denial = #"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#
                    return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(denial.utf8))
                }
                if second > 0 && op == "VirtualMachines" {
                    let body = String(decoding: reply.data, as: UTF8.self)
                        .replacingOccurrences(of: "Lab Guest", with: "Fresh \(second)")
                    return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
                }
                return reply
            }
            let value = try await reader.read()
            if second == 5 || second == 16 {
                XCTAssertFalse(value.canReadVMs)
                XCTAssertTrue(value.machines.isEmpty)
                if second == 5 {
                    XCTAssertNil(value.unread.items)
                    XCTAssertNil(value.interfaces?.items)
                }
            } else if second > 0 { XCTAssertEqual(value.machines.first?.name, "Fresh \(second)") }
            plan = batch.plan
        }
    }

    func testManualRequestsCoalesceWhileBusyAndStoppingRejectsLateProbe() async throws {
        let session = try await ready()
        let id = try XCTUnwrap(session.path)
        let log = PollLog()
        let first = try XCTUnwrap(session.startUpdates(id, probe: log.pauseFirst))
        await log.waitForProbe()
        XCTAssertNil(session.startUpdates(id, probe: log.pauseFirst))
        for _ in 0..<4 { session.refresh(id, probe: SimulatorServer.probe) }
        let count = await log.calls
        XCTAssertEqual(count, 1)
        await log.release()
        await first.value
        for _ in 0..<500 where session.updating {
            try await Task.sleep(for: .milliseconds(5))
        }
        let after = await log.calls
        XCTAssertEqual(after, 2)
        XCTAssertFalse(session.updating)
        let ended = try XCTUnwrap(session.updatesID)
        session.stopUpdates(ended)
        let delayed = PollLog()
        let work = try XCTUnwrap(session.startUpdates(id, probe: delayed.pauseFirst))
        await delayed.waitForProbe()
        let latest = try XCTUnwrap(session.updatesID)
        session.stopUpdates(ended)
        XCTAssertEqual(session.updatesID, latest)
        let stamp = session.readAt
        session.stopUpdates(latest)
        await delayed.release()
        await work.value
        XCTAssertNil(session.updatesID)
        XCTAssertFalse(session.updating)
        XCTAssertEqual(session.readAt, stamp)
        XCTAssertNotNil(session.value)
        try await clean(session)
    }

    func testTransientFailureKeepsTimestampAndManualRefreshRecovers() async throws {
        let session = try await ready("refresh")
        let path = try XCTUnwrap(session.path)
        let original = session.value
        let date = try XCTUnwrap(session.readAt)
        let log = PollLog()
        await session.startUpdates(path, probe: log.failOnce)?.value
        XCTAssertTrue(session.stale)
        XCTAssertEqual(session.value, original)
        XCTAssertEqual(session.readAt, date)
        XCTAssertNotNil(session.updatesID)
        await session.refresh(path, probe: SimulatorServer.probe)?.value
        XCTAssertFalse(session.stale)
        XCTAssertNotEqual(session.value?.free, original?.free)
        XCTAssertEqual(session.value?.canReadVMs, false)
        XCTAssertEqual(session.path, path)
        XCTAssertNotNil(session.updatesID)
        try await clean(session)
    }

    func testProfileRevisionPathAndIdentityLossStopAllFutureUpdates() async throws {
        for failure in ["revision", "path", "identity", "denied", "certificate"] {
            let session = try await ready()
            let path = try XCTUnwrap(session.path)
            let saved = try XCTUnwrap(session.selected)
            if failure == "revision" { _ = try await store.rename(saved, to: "Another") }
            if failure == "path" {
                let log = PollLog()
                let work = try XCTUnwrap(session.startUpdates(path, probe: log.pauseFirst))
                await log.waitForProbe()
                session.networkChanged(path)
                await log.release()
                await work.value
                XCTAssertEqual(session.failure, .connectionLost)
            } else {
                await session.startUpdates(path) { target, _ in
                    guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                        throw ReadFailure.invalid
                    }
                    let leaf = failure == "certificate"
                        ? ServerCertificate(endpoint: target, fingerprint: "other", expiry: .distantFuture, system: true)
                        : channel.certificate
                    return .ready(VerifiedServer(certificate: leaf, transfer: { _ in
                        if failure == "certificate" || failure == "revision" { XCTFail("Key released") }
                        throw failure == "identity" ? ReadFailure.identity : ReadFailure.denied
                    }))
                }?.value
                if failure == "revision" { XCTAssertEqual(session.issue, .changed) }
                if failure == "certificate" { XCTAssertEqual(session.failure, .certificateChanged) }
                if failure == "identity" { XCTAssertEqual(session.failure, .identity) }
                if failure == "denied" { XCTAssertEqual(session.failure, .denied) }
            }
            XCTAssertNil(session.value)
            XCTAssertNil(session.path)
            XCTAssertNil(session.updatesID)
            XCTAssertNil(session.readAt)
            XCTAssertFalse(session.stale)
            XCTAssertNil(session.startUpdates(path, probe: SimulatorServer.probe))
            try await clean(session)
        }
    }

    func testGuestAndOldSessionCannotStartAndSwitchDiscardsQueuedWork() async throws {
        let guest = try await ready(saved: false)
        XCTAssertFalse(guest.canUpdate)
        XCTAssertNil(guest.startUpdates(try XCTUnwrap(guest.path), probe: SimulatorServer.probe))
        let session = try await ready()
        let id = try XCTUnwrap(session.path)
        let log = PollLog()
        let work = try XCTUnwrap(session.startUpdates(id, probe: log.pauseFirst))
        await log.waitForProbe()
        session.refresh(id, probe: SimulatorServer.probe)
        session.select(try ServerEndpoint("https://dashboard.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "synthetic"
        await session.read()?.value
        await log.release()
        await work.value
        XCTAssertNil(session.startUpdates(id, probe: SimulatorServer.probe))
        XCTAssertEqual(session.value?.name, "Lab North")
        XCTAssertNil(session.updatesID)
        let calls = await log.calls
        XCTAssertEqual(calls, 1)
        try await clean(session)
    }
}

private actor PollLog {
    func firstApproval() -> Bool { calls += 1; return calls == 1 }
    private var operations: [String] = []
    private(set) var calls = 0
    private var gate: CheckedContinuation<Void, Never>?

    static func operation(_ request: URLRequest) -> String {
        guard let data = request.httpBody,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["operationName"] as? String else { return "missing" }
        return name
    }

    func record(_ request: URLRequest) { operations.append(Self.operation(request)) }
    func take() -> [String] { defer { operations = [] }; return operations }

    func pauseFirst(_ target: ServerEndpoint, _ expected: ServerCertificate?) async throws -> ProbeResult {
        calls += 1
        if calls == 1 { await withCheckedContinuation { gate = $0 } }
        return try await SimulatorServer.probe(target, expected: expected)
    }

    func failOnce(_ target: ServerEndpoint, _ expected: ServerCertificate?) async throws -> ProbeResult {
        calls += 1
        if calls == 1 { throw ReadFailure.unavailable }
        return try await SimulatorServer.refreshProbe(target, expected: expected)
    }

    func release() { gate?.resume(); gate = nil }
    func waitForProbe() async {
        for _ in 0..<500 {
            if gate != nil { return }
            try? await Task.sleep(for: .milliseconds(4))
        }
        XCTFail("No pending probe")
    }
}
#endif
