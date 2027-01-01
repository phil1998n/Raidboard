// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerDemandTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())
    private let source = DemandSource()
    private let overview = ["Identity", "Me", "System", "Array", "Temperatures", "Network", "Ups",
                            "NotificationList", "NotificationList"]

    private func ready() async throws -> ServerAccess {
        let owner = ServerAccess(store: store)
        owner.select(try ServerEndpoint("https://dashboard.invalid"))
        await owner.check(SimulatorServer.probe)?.value
        owner.key = "synthetic"
        await owner.read(.save("Office"))?.value
        XCTAssertNotNil(owner.value)
        return owner
    }

    func testConnectedAppReadsAllTabsTogetherAndSwitchesWithoutWaiting() async throws {
        let owner = ServerAccess(store: store, automaticEnrollment: true)
        owner.select(try ServerEndpoint("https://dashboard.invalid"))
        await owner.check(SimulatorServer.probe)?.value
        owner.key = "synthetic"
        await owner.read(.save("Office"))?.value
        let id = try XCTUnwrap(owner.path)
        await owner.startUpdates(id, probe: source.probe)?.value
        let first = await source.take()
        XCTAssertEqual(Set(first), ["Identity", "Me", "System", "Array", "Temperatures", "Containers",
                                    "VirtualMachines", "Network", "Ups", "Shares", "NotificationList"])
        let run = try XCTUnwrap(owner.updatesID)
        for area in DashboardArea.allCases.reversed() {
            XCTAssertNil(owner.showArea(area, during: run))
            XCTAssertFalse(owner.checkingArea)
            XCTAssertFalse(owner.stale)
        }
        // Actions of the new tab are available at once.
        owner.showArea(.containers, during: run)
        let service = try XCTUnwrap(owner.value?.containers.first)
        XCTAssertEqual(owner.updates?.area, .containers)
        XCTAssertNotNil(service)
        let none = await source.take()
        XCTAssertEqual(none, [])
        try await clean(owner)
    }

    private func clean(_ owner: ServerAccess) async throws {
        owner.reset()
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    func testOverviewDoesNotRequestServicesOrSharesButExplicitRefreshStillReadsEverything() async throws {
        let owner = try await ready()
        let id = try XCTUnwrap(owner.path)
        let before = try XCTUnwrap(owner.value)
        await owner.startUpdates(id, probe: source.probe)?.value
        let actual = await source.take()
        XCTAssertEqual(actual, overview)
        XCTAssertEqual(owner.value?.containers, before.containers)
        XCTAssertEqual(owner.value?.machines, before.machines)
        XCTAssertEqual(owner.value?.shares, before.shares)
        await owner.refresh(id, probe: source.probe)?.value
        let full = await source.take()
        XCTAssertEqual(full, ["Identity", "Me", "System", "Array", "Temperatures", "Containers",
                              "VirtualMachines", "Network", "Ups", "Shares", "NotificationList", "NotificationList"])
        try await clean(owner)
    }

    func testEachTabFetchesOnlyItsOwnSectionsAndSkipsReselectionAndOldHandles() async throws {
        let owner = try await ready()
        let id = try XCTUnwrap(owner.path)
        await owner.startUpdates(id, area: .containers, probe: source.probe)?.value
        let first = await source.take()
        XCTAssertEqual(first, ["Identity", "Me", "Containers"])
        let run = try XCTUnwrap(owner.updatesID)
        XCTAssertNil(owner.showArea(.containers, during: run))
        XCTAssertNil(owner.showArea(.overview, during: UUID()))
        for (area, operations) in [
            (DashboardArea.machines, ["VirtualMachines"]),
            (.storage, ["Array", "Shares"]),
            (.manage, ["Network", "Ups", "NotificationList", "NotificationList"]),
            (.overview, ["System", "Temperatures"]),
            (.containers, ["Containers"])
        ] {
            let task = try XCTUnwrap(owner.showArea(area, during: run))
            XCTAssertTrue(owner.checkingArea)
            await task.value
            XCTAssertFalse(owner.checkingArea)
            let actual = await source.take()
            XCTAssertEqual(actual, ["Identity", "Me"] + operations, area.rawValue)
        }
        owner.stopUpdates(run)
        XCTAssertNil(owner.showArea(.manage, during: run))
        XCTAssertTrue(owner.stale)
        await owner.startUpdates(id, area: .storage, probe: source.probe)?.value
        XCTAssertNil(owner.showArea(.overview, during: run))
        let restart = await source.take()
        XCTAssertEqual(restart, ["Identity", "Me", "Array", "Shares"])
        try await clean(owner)
    }

    func testSuspendedDeadlinesNeverDriveTimerAndResumeFetchesOnlyMissingOrDueSections() async throws {
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        var plan = ServerPollPlan()
        for (second, area, expected, wait) in [
            (0, DashboardArea?.none, ["System", "Array", "Temperatures", "Containers", "VirtualMachines",
                                      "Network", "Ups", "Shares", "NotificationList", "NotificationList"], 5),
            (5, .machines, [], 5),
            (10, .machines, ["VirtualMachines"], 10),
            (20, .containers, ["Containers"], 10),
            (90, .storage, ["Array", "Shares"], 10),
            (92, .overview, ["System", "Temperatures", "Network", "Ups", "NotificationList", "NotificationList"], 5),
            (97, .overview, ["System"], 3)
        ] {
            let batch = ServerBatch(previous: plan, now: .seconds(second), area: area)
            let reader = try ServerReader(endpoint: endpoint, key: Data("synthetic".utf8),
                                          batch: batch, send: source.transfer)
            let value = try await reader.read()
            let actual = await source.take()
            XCTAssertEqual(actual, ["Identity", "Me"] + expected, "\(second)")
            XCTAssertEqual(value.containers.count, 2)
            XCTAssertEqual(value.machines.count, 1)
            plan = batch.plan
            XCTAssertEqual(plan.wait(from: .seconds(second)), .seconds(wait), "\(second)")
        }
    }

    func testLateProbeAndQueuedRefreshCannotPublishAfterTwoFastTabChanges() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        await source.pauseNext()
        let task = try XCTUnwrap(owner.startUpdates(path, area: .machines, probe: source.probe))
        let run = try XCTUnwrap(owner.updatesID)
        await source.waitForProbe()
        owner.refresh(path, probe: source.probe)
        owner.showArea(.manage, during: run)
        let latest = try XCTUnwrap(owner.showArea(.containers, during: run))
        XCTAssertTrue(owner.checkingArea)
        await source.release()
        await task.value
        await latest.value
        XCTAssertEqual(owner.updatesID, run)
        XCTAssertFalse(owner.checkingArea)
        let actual = await source.take()
        XCTAssertEqual(actual, ["Identity", "Me", "Containers"])
        try await clean(owner)
    }

    func testProfileChangeDuringDelayedTabSwitchClosesSessionBeforeKeyTransfer() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        await owner.startUpdates(path, area: .containers, probe: source.probe)?.value
        _ = await source.take()
        await source.pauseNext()
        let task = try XCTUnwrap(owner.showArea(.machines, during: XCTUnwrap(owner.updatesID)))
        await source.waitForProbe()
        _ = try await store.rename(XCTUnwrap(owner.selected), to: "Another")
        await source.release()
        await task.value
        let calls = await source.take()
        XCTAssertEqual(calls, [])
        XCTAssertNil(owner.value)
        XCTAssertNil(owner.updatesID)
        XCTAssertFalse(owner.checkingArea)
        XCTAssertEqual(owner.issue, .changed)
        try await clean(owner)
    }

    func testHiddenPermissionLossAndRecoveryDoNotRestoreOldCountersOrSendHiddenQueries() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        await source.restrict(true)
        await owner.startUpdates(path, area: .storage, probe: source.probe)?.value
        let run = try XCTUnwrap(owner.updatesID)
        let denied = await source.take()
        XCTAssertEqual(denied, ["Identity", "Me", "Array"])
        XCTAssertEqual(owner.value?.canReadVMs, false)
        XCTAssertNil(owner.value?.interfaces?.items)
        XCTAssertEqual(owner.value?.containers.count, 0)
        let saved = try ReadingTarget(XCTUnwrap(owner.selected))
        let preview = try await store.lastRead(saved, now: Date())
        XCTAssertNil(preview?.machines)
        XCTAssertNil(preview?.containers)
        await source.restrict(false)
        await owner.showArea(.containers, during: run)?.value
        let restored = await source.take()
        XCTAssertEqual(restored, ["Identity", "Me", "Containers"])
        XCTAssertEqual(owner.value?.machines.count, 0)
        XCTAssertNil(owner.value?.interfaces?.items)
        await owner.showArea(.machines, during: run)?.value
        XCTAssertEqual(owner.value?.machines.count, 1)
        XCTAssertNil(owner.value?.interfaces?.items)
        try await clean(owner)
    }

    func testFailedHiddenSectionDoesNotDriveVisibleWarningOrAdvanceOfflineSummary() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        let saved = try ReadingTarget(XCTUnwrap(owner.selected))
        let original = try await store.lastRead(saved, now: Date())
        await source.failServices(true)
        await owner.startUpdates(path, area: .containers, probe: source.probe)?.value
        let run = try XCTUnwrap(owner.updatesID)
        XCTAssertTrue(owner.stale)
        XCTAssertEqual(owner.value?.containers.count, 2)
        await owner.showArea(.machines, during: run)?.value
        XCTAssertFalse(owner.stale)
        let unchanged = try await store.lastRead(saved, now: Date())
        XCTAssertEqual(unchanged, original)
        await source.failServices(false)
        await owner.showArea(.containers, during: run)?.value
        XCTAssertFalse(owner.stale)
        let latest = try await store.lastRead(saved, now: Date())
        XCTAssertNotEqual(latest?.id, original?.id)
        try await clean(owner)
    }
}

private actor DemandSource {
    private var ops: [String] = []
    func take() -> [String] { defer { ops = [] }; return ops }

    private var gate: CheckedContinuation<Void, Never>?
    private var waiting = false
    private var limited = false
    private var fail = false

    func pauseNext() { waiting = true }
    func release() { gate?.resume(); gate = nil }
    func restrict(_ value: Bool) { limited = value }
    func failServices(_ value: Bool) { fail = value }

    func waitForProbe() async {
        for _ in 0..<500 {
            if gate != nil { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("No pending probe")
    }

    func probe(_ target: ServerEndpoint, _ expected: ServerCertificate?) async throws -> ProbeResult {
        if waiting {
            waiting = false
            await withCheckedContinuation { gate = $0 }
        }
        guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: expected) else {
            throw ReadFailure.invalid
        }
        return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
            try await self.transfer(request)
        }))
    }

    func transfer(_ request: URLRequest) async throws -> ServerReply {
        let fields = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        let op = fields?["operationName"] as? String ?? "?"
        ops.append(op)
        if fail && op == "Containers" { throw ReadFailure.unavailable }
        let reply = try await SimulatorServer.reply(request)
        if limited && op == "Me" {
            let body = #"{"data":{"me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]}]}}}"#
            return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
        }
        return reply
    }
}
#endif
