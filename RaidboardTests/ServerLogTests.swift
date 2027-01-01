// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerLogTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())
    private let line = #"{"timestamp":"2026-12-30T09:54:00.123456789Z","message":"entry"}"#

    private func ready(saved: Bool = true, host: String = "dashboard") async throws -> (ServerAccess, UUID, Overview.Service) {
        let owner = ServerAccess(store: store)
        owner.select(try ServerEndpoint("https://" + host + ".invalid"))
        await owner.check(SimulatorServer.probe)?.value
        owner.key = "synthetic"
        await owner.read(saved ? .save("Office") : .guest)?.value
        let target = try XCTUnwrap(owner.value?.containers.first)
        owner.navigation[.containers] = [.container(target.id)]
        return (owner, try XCTUnwrap(owner.path), target)
    }

    private func clean(_ owner: ServerAccess) async throws {
        owner.reset()
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    private func body(_ lines: String, id: String = "docker:1") -> String {
        #"{"data":{"docker":{"id":"docker:lab","logs":{"containerId":"\#(id)","lines":[\#(lines)]}}}}"#
    }

    func testSavedPrivateLeafIsReverifiedForEachDetailWithoutTrustingAReplacement() async throws {
        let owner = ServerAccess(store: store)
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        let leaf = ServerCertificate(endpoint: endpoint, fingerprint: String(repeating: "AB:", count: 31) + "AB",
                                     expiry: .distantFuture, system: false)
        let probe: ServerAccess.Probe = { target, expected in
            XCTAssertEqual(target, endpoint)
            guard let expected else { return .review(leaf) }
            XCTAssertEqual(expected, leaf)
            return .ready(VerifiedServer(certificate: leaf, transfer: SimulatorServer.reply))
        }
        owner.select(endpoint)
        await owner.check(probe)?.value
        let review = try XCTUnwrap(owner.review)
        owner.compared = true
        await owner.approve(review, probe: probe)?.value
        owner.key = "synthetic"
        await owner.read(.save("Home"))?.value
        let path = try XCTUnwrap(owner.path)
        let item = try XCTUnwrap(owner.value?.containers.first)
        owner.navigation[.containers] = [.container(item.id)]
        await owner.openLogs(path, item: item, probe: probe)?.value
        XCTAssertFalse(try XCTUnwrap(owner.detail?.logs).get().isEmpty)
        let sheet = try XCTUnwrap(owner.detail)
        await owner.refreshLogs(sheet.id) { _, expected in
            XCTAssertNil(expected)
            return .review(ServerCertificate(endpoint: endpoint, fingerprint: String(repeating: "CC:", count: 31) + "CC",
                                              expiry: .distantFuture, system: false))
        }?.value
        XCTAssertNil(owner.value)
        XCTAssertNil(owner.detail)
        XCTAssertEqual(owner.failure, .certificateChanged)
        try await clean(owner)
    }

    func testLogVariablesAreSeparatedAndExcludedFromOrdinaryRefresh() throws {
        let target = try ServerEndpoint("https://dashboard.invalid")
        let id = #"docker:quotes"{}"#
        let query = ServerQuery.containerLogs(id)
        XCTAssertFalse(query.needed(in: nil))
        for area in DashboardArea.allCases { XCTAssertFalse(query.needed(in: area)) }
        XCTAssertNil(query.interval)
        let request = try query.request(for: target, key: "synthetic")
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(fields["operationName"] as? String, "ContainerLogs")
        XCTAssertEqual(fields["query"] as? String,
            "query ContainerLogs ($id: PrefixedID!, $tail: Int!) { docker { id logs(id: $id, tail: $tail) { containerId lines { timestamp message } } } }")
        let variables = try XCTUnwrap(fields["variables"] as? [String: Any])
        XCTAssertEqual(variables["id"] as? String, id)
        XCTAssertEqual(variables["tail"] as? Int, 300)
        XCTAssertEqual(variables.count, 2)
    }

    func testNoGuestWrongRouteOrMissingLogGrantCanStartReading() async throws {
        for (saved, host) in [(false, "dashboard"), (true, "nologs")] {
            let (owner, path, item) = try await ready(saved: saved, host: host)
            XCTAssertFalse(owner.canOpenLogs)
            XCTAssertEqual(owner.canMeasure, saved)
            XCTAssertNil(owner.openLogs(path, item: item, probe: SimulatorServer.probe))
            try await clean(owner)
        }
        let (owner, path, item) = try await ready()
        XCTAssertTrue(owner.canOpenLogs)
        XCTAssertNil(owner.openLogs(UUID(), item: item, probe: SimulatorServer.probe))
        owner.navigation[.containers] = []
        XCTAssertNil(owner.openLogs(path, item: item, probe: SimulatorServer.probe))
        try await clean(owner)
    }

    func testEveryLogRefreshRechecksTrustAccessAndInventoryAndReplacesAllLines() async throws {
        let (owner, path, item) = try await ready()
        let timestamp = owner.readAt
        let source = DetailSource(body(Array(repeating: line, count: 300).joined(separator: ",")), replace: "ContainerLogs")
        await owner.openLogs(path, item: item, probe: source.probe)?.value
        let sheet = try XCTUnwrap(owner.detail)
        let first = try XCTUnwrap(sheet.logs).get()
        XCTAssertEqual(first.count, 300)
        XCTAssertEqual(first.first?.timestamp, "2026-12-30T09:54:00.123456789Z")
        XCTAssertNil(owner.openUsage(path, item: item, probe: source.probe))
        XCTAssertNil(owner.refreshLogs(UUID(), probe: source.probe))
        let second = DetailSource(body(""), replace: "ContainerLogs")
        let repeatRead = try XCTUnwrap(owner.refreshLogs(sheet.id, probe: second.probe))
        XCTAssertNil(owner.refreshLogs(sheet.id, probe: second.probe))
        await repeatRead.value
        XCTAssertTrue(try XCTUnwrap(sheet.logs).get().isEmpty)
        for trace in [source, second] {
            let calls = await trace.calls
            XCTAssertEqual(calls, ["probe", "Identity", "Me", "ContainersBasic", "ContainerLogs"])
        }
        XCTAssertEqual(owner.readAt, timestamp)
        owner.closeDetail(sheet.id)
        XCTAssertNil(sheet.logs)
        XCTAssertNil(owner.refreshLogs(sheet.id, probe: source.probe))
        try await clean(owner)
    }

    func testMalformedPartialAndOversizedLogRefreshNeverRetainOldLines() async throws {
        let (owner, path, item) = try await ready()
        for raw in [
            body(Array(repeating: line, count: 301).joined(separator: ",")),
            body(line.replacingOccurrences(of: "entry", with: String(repeating: "ä", count: 8193))),
            body(line.replacingOccurrences(of: "timestamp", with: "missing")),
            body(line.replacingOccurrences(of: "2026-12-30", with: "2026-02-29")),
            body(line).replacingOccurrences(of: "docker:lab", with: " "),
            body(line).replacingOccurrences(of: #""data":"#, with: #""errors":[{"message":"PRIVATE"}],"data":"#),
            body(line).replacingOccurrences(of: #""entry""#, with: "null"),
            #"{"data":{"docker":{"logs":null}}}"#
        ] {
            await owner.openLogs(path, item: item, probe: SimulatorServer.probe)?.value
            let sheet = try XCTUnwrap(owner.detail)
            XCTAssertEqual(try XCTUnwrap(sheet.logs).get().count, 2)
            await owner.refreshLogs(sheet.id, probe: DetailSource(raw, replace: "ContainerLogs").probe)?.value
            guard case .failure = sheet.logs else { return XCTFail("Accepted invalid logs") }
            XCTAssertNotNil(owner.value)
            owner.closeDetail(sheet.id)
        }
        try await clean(owner)
    }

    func testSameNameReplacementLostGrantMismatchedLogIDAndCredentialFailureKillSession() async throws {
        for (op, raw, expected) in [
            ("Me", SimulatorServer.noLogAccount, ReadFailure.denied),
            ("ContainersBasic", #"{"data":{"docker":{"containers":[{"id":"docker:8","names":["/notes"],"state":"RUNNING","image":"lab/image:v3"}]}}}"#, .identity),
            ("ContainerLogs", body(line, id: "docker:2"), .identity),
            ("ContainerLogs", body("", id: " "), .identity),
            ("ContainerLogs", #"{"errors":[{"extensions":{"code":"UNAUTHORIZED"}}]}"#, .denied),
            ("ContainerLogs", #"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#, .denied)
        ] {
            let (owner, path, item) = try await ready()
            await owner.openLogs(path, item: item, probe: SimulatorServer.probe)?.value
            let sheet = try XCTUnwrap(owner.detail)
            let trace = DetailSource(raw, replace: op)
            await owner.refreshLogs(sheet.id, probe: trace.probe)?.value
            let calls = await trace.calls
            XCTAssertEqual(calls.last, op)
            XCTAssertEqual(owner.failure, expected)
            XCTAssertNil(sheet.logs)
            XCTAssertNil(owner.value)
            XCTAssertNil(owner.detail)
            try await clean(owner)
        }
    }

    func testDashboardRevocationOfOnlyLogGrantClosesLogSheet() async throws {
        let (owner, path, item) = try await ready()
        await owner.openLogs(path, item: item, probe: SimulatorServer.probe)?.value
        let sheet = try XCTUnwrap(owner.detail)
        let source = DetailSource(SimulatorServer.noLogAccount, replace: "Me")
        await owner.startUpdates(path, area: .containers, probe: source.probe)?.value
        XCTAssertNil(sheet.logs)
        XCTAssertNil(owner.detail)
        XCTAssertTrue(owner.canMeasure)
        XCTAssertFalse(owner.canOpenLogs)
        let calls = await source.calls
        XCTAssertFalse(calls.contains("ContainerLogs"))
        try await clean(owner)
    }

    func testChangedCertificateCannotReceiveAnyAuthenticatedLogRequest() async throws {
        let (owner, path, item) = try await ready()
        await owner.openLogs(path, item: item, probe: SimulatorServer.probe)?.value
        let sheet = try XCTUnwrap(owner.detail)
        let source = DetailSource(replace: "ContainerLogs")
        await owner.refreshLogs(sheet.id) { target, _ in
            let leaf = ServerCertificate(endpoint: target, fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"),
                                         expiry: .distantFuture, system: true)
            return .ready(VerifiedServer(certificate: leaf, transfer: source.transfer))
        }?.value
        let calls = await source.calls
        XCTAssertTrue(calls.isEmpty)
        XCTAssertEqual(owner.failure, .certificateChanged)
        XCTAssertNil(sheet.logs)
        XCTAssertNil(owner.value)
        try await clean(owner)
    }

    func testReadChecksContainerIdentifierBytesBeforeExposingRows() throws {
        let page = try JSONDecoder().decode(ContainerLogPage.self, from: Data(
            #"{"containerId":"docker:\u00E9","lines":[]}"#.utf8))
        XCTAssertThrowsError(try page.checked(for: "docker:e\u{301}"))
        XCTAssertTrue(try page.checked(for: "docker:\u{E9}").isEmpty)
    }

    func testLeavingContainersDuringPollingRevokesLogSheetBeforeNewAreaReturns() async throws {
        let (owner, path, item) = try await ready()
        await owner.startUpdates(path, area: .containers, probe: SimulatorServer.probe)?.value
        let run = try XCTUnwrap(owner.updatesID)
        await owner.openLogs(path, item: item, probe: SimulatorServer.probe)?.value
        let sheet = try XCTUnwrap(owner.detail)
        XCTAssertNotNil(sheet.logs)
        XCTAssertNil(owner.showArea(.overview, during: UUID()))
        XCTAssertNotNil(sheet.logs)
        let change = try XCTUnwrap(owner.showArea(.overview, during: run))
        XCTAssertNil(sheet.logs)
        XCTAssertNil(owner.detail)
        await change.value
        XCTAssertFalse(owner.canOpenLogs)
        XCTAssertNil(owner.openLogs(path, item: item, probe: SimulatorServer.probe))
        XCTAssertNil(owner.refreshLogs(sheet.id, probe: SimulatorServer.probe))
        await owner.showArea(.containers, during: run)?.value
        XCTAssertNil(owner.detail)
        XCTAssertTrue(owner.canOpenLogs)
        try await clean(owner)
    }

    func testLostLogAccessDuringDelayedTransferCannotRepublishOldLines() async throws {
        let (owner, path, item) = try await ready()
        let delayed = DetailSource(replace: "ContainerLogs", hold: true)
        let request = try XCTUnwrap(owner.openLogs(path, item: item, probe: delayed.probe))
        let sheet = try XCTUnwrap(owner.detail)
        await delayed.wait()
        let denial = DetailSource(SimulatorServer.noLogAccount, replace: "Me")
        await owner.startUpdates(path, area: .containers, probe: denial.probe)?.value
        XCTAssertFalse(owner.canOpenLogs)
        XCTAssertNil(owner.detail)
        await delayed.release()
        await request.value
        XCTAssertNil(sheet.logs)
        XCTAssertNil(owner.detail)
        XCTAssertNotNil(owner.value)
        try await clean(owner)
    }

    func testCloseWhileCheckingInventorySendsNoLogRequest() async throws {
        let (owner, path, item) = try await ready()
        let source = DetailSource(replace: "ContainersBasic", hold: true)
        let task = try XCTUnwrap(owner.openLogs(path, item: item, probe: source.probe))
        await source.wait()
        let sheet = try XCTUnwrap(owner.detail)
        owner.closeDetail(sheet.id)
        await source.release()
        await task.value
        let calls = await source.calls
        XCTAssertEqual(calls, ["probe", "Identity", "Me", "ContainersBasic"])
        XCTAssertNil(sheet.logs)
        XCTAssertNil(owner.detail)
        try await clean(owner)
    }

    func testRefreshHidesPreviousTextUntilChecksFinishAndNeverArchivesMessages() async throws {
        let (owner, path, item) = try await ready()
        let target = try ReadingTarget(XCTUnwrap(owner.selected))
        let before = try await store.lastRead(target, now: Date())
        XCTAssertNotNil(before)
        await owner.openLogs(path, item: item, probe: SimulatorServer.probe)?.value
        let sheet = try XCTUnwrap(owner.detail)
        let lines = try XCTUnwrap(sheet.logs).get()
        XCTAssertFalse(String(reflecting: lines).contains("Worker online"))
        let source = DetailSource(body(line), replace: "ContainerLogs", hold: true)
        let request = try XCTUnwrap(owner.refreshLogs(sheet.id, probe: source.probe))
        await source.wait()
        XCTAssertNil(sheet.logs)
        await source.release()
        await request.value
        XCTAssertEqual(try XCTUnwrap(sheet.logs).get().map(\.message), ["entry"])
        let after = try await store.lastRead(target, now: Date())
        XCTAssertEqual(after, before)
        owner.closeDetail(sheet.id)
        XCTAssertNil(sheet.logs)
        try await clean(owner)
    }

    func testLateLogReplyCannotReopenClosedSheetOrOverwriteAnotherContainer() async throws {
        for event in ["reopen", "switch", "loss", "cancel", "rename", "back"] {
            let (owner, path, item) = try await ready()
            await owner.openLogs(path, item: item, probe: SimulatorServer.probe)?.value
            let sheet = try XCTUnwrap(owner.detail)
            let source = DetailSource(replace: "ContainerLogs", hold: true)
            let task = try XCTUnwrap(owner.refreshLogs(sheet.id, probe: source.probe))
            await source.wait()
            switch event {
            case "reopen":
                owner.closeDetail(sheet.id)
                let other = try XCTUnwrap(owner.value?.containers.last)
                owner.navigation[.containers] = [.container(other.id)]
                await owner.openLogs(path, item: other, probe: SimulatorServer.probe)?.value
                owner.closeDetail(sheet.id)
            case "switch": owner.select(try ServerEndpoint("https://other.invalid"))
            case "loss": owner.networkChanged(path)
            case "rename": _ = try await store.rename(XCTUnwrap(owner.selected), to: "Another")
            case "back": owner.navigation[.containers] = []
            default: task.cancel()
            }
            await source.release()
            await task.value
            XCTAssertNil(sheet.logs, event)
            if event == "reopen" { XCTAssertTrue(try XCTUnwrap(owner.detail?.logs).get().isEmpty) }
            else { XCTAssertNil(owner.detail, event) }
            if event == "rename" { XCTAssertEqual(owner.issue, .changed) }
            try await clean(owner)
        }
    }
}
#endif
