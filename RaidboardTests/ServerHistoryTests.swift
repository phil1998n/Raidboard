// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerHistoryTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())

    private func ready(saved: Bool = true) async throws -> ServerAccess {
        let session = ServerAccess(store: store)
        session.select(try ServerEndpoint("https://dashboard.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "synthetic"
        await session.read(saved ? .save("Office") : .guest)?.value
        XCTAssertNotNil(session.value)
        return session
    }

    private func clean(_ access: ServerAccess) async throws {
        access.reset()
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    func testOutOfSchemaCountersAndMalformedMissingFileCannotBeDisplayed() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        for body in [
            #"{"data":{"parityHistory":[{"status":"COMPLETED","date":"2026-03-01T10:00:00Z","duration":2147483648}]}}"#,
            #"{"data":{"parityHistory":[{"status":"FAILED","date":"2026-03-01T10:00:00Z","errors":2147483648}]}}"#,
            #"{"errors":[{"message":"Parity history file not found:    ","extensions":{"code":"INTERNAL_SERVER_ERROR"}}]}"#
        ] {
            await owner.openHistory(path, probe: HistorySource(body).probe)?.value
            let sheet = try XCTUnwrap(owner.detail)
            XCTAssertNil(sheet.runs?.items)
            owner.closeDetail(sheet.id)
        }
        try await clean(owner)
    }

    func testProfileChangedWhileAwaitingRunsCannotPublishTheReply() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        let saved = try XCTUnwrap(owner.selected)
        let source = HistorySource(hold: true)
        let work = try XCTUnwrap(owner.openHistory(path, probe: source.probe))
        await source.waitForHistory()
        let sheet = try XCTUnwrap(owner.detail)
        _ = try await store.rename(saved, to: "Another")
        await source.release()
        await work.value
        XCTAssertNil(sheet.runs)
        XCTAssertNil(owner.detail)
        XCTAssertNil(owner.value)
        XCTAssertEqual(owner.issue, .changed)
        try await clean(owner)
    }

    func testFreshReadIsBoundToOneSessionAndDoesNotAdvanceTheOverview() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        let date = owner.readAt
        let trace = HistorySource()
        XCTAssertNil(owner.openHistory(UUID(), probe: trace.probe))
        let work = try XCTUnwrap(owner.openHistory(path, probe: trace.probe))
        XCTAssertNil(owner.openHistory(path, probe: trace.probe))
        await work.value
        let calls = await trace.calls
        XCTAssertEqual(calls, ["Identity", "Me", "ParityHistory"])
        let history = try XCTUnwrap(owner.detail)
        let values = try XCTUnwrap(history.runs?.items)
        XCTAssertEqual(values.map(\.status), ["FAILED", "COMPLETED"])
        XCTAssertEqual(values.first?.bytesPerSecond, 128_500_000)
        XCTAssertEqual(owner.readAt, date)
        XCTAssertTrue(owner.key.isEmpty)
        owner.closeDetail(history.id)
        XCTAssertNil(history.runs)
        XCTAssertNil(owner.detail)
        XCTAssertNotNil(owner.value)
        try await clean(owner)
    }

    func testNoGuestOrStaleHistoryAndNoScheduledOperation() async throws {
        let guest = try await ready(saved: false)
        XCTAssertFalse(guest.canReadHistory)
        XCTAssertNil(guest.openHistory(try XCTUnwrap(guest.path), probe: SimulatorServer.probe))
        try await clean(guest)
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        await owner.startUpdates(path, area: .storage) { _, _ in throw ReadFailure.unavailable }?.value
        XCTAssertTrue(owner.stale)
        XCTAssertNil(owner.openHistory(path, probe: SimulatorServer.probe))
        XCTAssertNil(ServerQuery.parityHistory.interval)
        for area in DashboardArea.allCases { XCTAssertFalse(ServerQuery.parityHistory.needed(in: area)) }
        try await clean(owner)
    }

    func testOnlySpecificMissingFileOrEmptyListMeansNoChecks() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        for body in [
            #"{"data":{"parityHistory":[]}}"#,
            #"{"data":null,"errors":[{"message":"Parity history file not found: /boot/config/parity-checks.log","extensions":{"code":"INTERNAL_SERVER_ERROR"}}]}"#
        ] {
            let source = HistorySource(body)
            await owner.openHistory(path, probe: source.probe)?.value
            XCTAssertEqual(owner.detail?.runs?.items, [])
            if let history = owner.detail { owner.closeDetail(history.id) }
        }
        try await clean(owner)
    }

    func testBadRowsPartialDataAndOversizedRepliesCannotLookEmptyOrLeakRawMessages() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        let row = #"{"status":"COMPLETED","date":"2026-03-01T10:00:00Z"}"#
        for body in [
            #"{"errors":[{"message":"PRIVATE history file not found","extensions":{"code":"INTERNAL_SERVER_ERROR"}}]}"#,
            #"{"data":{"parityHistory":[]},"errors":[{"message":"Parity history file not found: /fake","extensions":{"code":"INTERNAL_SERVER_ERROR"}}]}"#,
            #"{"data":{"parityHistory":[{"status":"FAILED","errors":-1}]}}"#,
            #"{"data":{"parityHistory":[{"date":"2099-01-01T00:00:00Z","status":"COMPLETED"}]}}"#,
            #"{"data":{"parityHistory":[{"date":"2026-02-31T12:22:00Z"}]}}"#,
            #"{"data":{"parityHistory":[{"status":"COMPLETED","date":null}]}}"#,
            #"{"data":{"parityHistory":["# + Array(repeating: row, count: 1025).joined(separator: ",") + "]}}",
            #"{"data":{"parityHistory":[]}}"# + String(repeating: " ", count: 1_048_576)
        ] {
            await owner.openHistory(path, probe: HistorySource(body).probe)?.value
            let history = try XCTUnwrap(owner.detail)
            guard case .unavailable = history.runs else { return XCTFail("Accepted invalid history") }
            XCTAssertNotNil(owner.value)
            XCTAssertFalse(String(describing: history.runs).contains("PRIVATE"))
            owner.closeDetail(history.id)
        }
        try await clean(owner)
    }

    func testWrongIdentityPermissionLossAndDemoInjectionInvalidateTheWholeRead() async throws {
        for (op, body, failure) in [
            ("Identity", #"{"data":{"info":{"id":"other","os":{"hostname":"Lab North"},"versions":{"core":{"unraid":"7.3.1"}}}}}"#, ReadFailure.identity),
            ("Me", #"{"data":{"me":{"roles":["VIEWER"],"permissions":[]}}}"#, .denied),
            ("Me", #"{"data":{"me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]}]}}}"#, .denied),
            ("ParityHistory", #"{"errors":[{"message":"Parity history file not found: /private","extensions":{"code":"FORBIDDEN"}}]}"#, .denied),
            ("ParityHistory", #"{"extensions":{"fixtureProfile":"tower"},"data":{"parityHistory":[]}}"#, .identity)
        ] {
            let owner = try await ready()
            let source = HistorySource(body, replace: op)
            await owner.openHistory(try XCTUnwrap(owner.path), probe: source.probe)?.value
            let calls = await source.calls
            XCTAssertEqual(calls.last, op)
            XCTAssertNil(owner.detail)
            XCTAssertNil(owner.value)
            XCTAssertEqual(owner.failure, failure)
            try await clean(owner)
        }
    }

    func testLateReplyCannotReplaceReopenedHistoryOrSurviveAPathChange() async throws {
        let owner = try await ready()
        let path = try XCTUnwrap(owner.path)
        let source = HistorySource(hold: true)
        let work = try XCTUnwrap(owner.openHistory(path, probe: source.probe))
        await source.waitForHistory()
        let old = try XCTUnwrap(owner.detail)
        owner.closeDetail(old.id)
        await owner.openHistory(path, probe: SimulatorServer.probe)?.value
        owner.closeDetail(old.id)
        await source.release()
        await work.value
        XCTAssertNil(old.runs)
        let current = try XCTUnwrap(owner.detail)
        XCTAssertEqual(current.runs?.items?.count, 2)
        owner.networkChanged(path)
        XCTAssertNil(current.runs)
        XCTAssertNil(owner.detail)
        XCTAssertNil(owner.value)
        try await clean(owner)
    }

    func testChangedCertificateAndRenamedProfileNeverReadWithTheOldKey() async throws {
        for rename in [false, true] {
            let owner = try await ready()
            let path = try XCTUnwrap(owner.path)
            let saved = try XCTUnwrap(owner.selected)
            await owner.openHistory(path) { [store] target, _ in
                if rename { _ = try await store.rename(saved, to: "Another") }
                guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                    throw ReadFailure.invalid
                }
                let changed = ServerCertificate(endpoint: target, fingerprint: String(repeating: "DC", count: 32),
                                                expiry: channel.certificate.expiry, system: true)
                return .ready(VerifiedServer(certificate: rename ? channel.certificate : changed, transfer: { _ in
                    XCTFail("Transferred key after binding changed")
                    throw ReadFailure.denied
                }))
            }?.value
            XCTAssertNil(owner.value)
            XCTAssertNil(owner.detail)
            if rename { XCTAssertEqual(owner.issue, .changed) }
            else { XCTAssertEqual(owner.failure, .certificateChanged) }
            try await clean(owner)
        }
    }
}

private actor HistorySource {
    private let body: String?
    private let replace: String
    private let hold: Bool
    private var gate: CheckedContinuation<Void, Never>?
    private(set) var calls: [String] = []

    init(_ body: String? = nil, replace: String = "ParityHistory", hold: Bool = false) {
        self.body = body
        self.replace = replace
        self.hold = hold
    }

    func probe(_ target: ServerEndpoint, _ expected: ServerCertificate?) async throws -> ProbeResult {
        guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: expected) else {
            throw ReadFailure.invalid
        }
        return .ready(VerifiedServer(certificate: channel.certificate, transfer: transfer))
    }

    func waitForHistory() async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while gate == nil && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(gate)
    }
    func release() { gate?.resume(); gate = nil }

    func transfer(_ request: URLRequest) async throws -> ServerReply {
        let fields = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        let op = fields?["operationName"] as? String ?? ""
        calls.append(op)
        if op == "ParityHistory" {
            XCTAssertEqual(fields?["query"] as? String, "query ParityHistory { parityHistory { date duration speed status errors } }")
            if hold { await withCheckedContinuation { gate = $0 } }
        }
        let reply = try await SimulatorServer.reply(request)
        guard let body, op == replace else { return reply }
        return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
    }
}
#endif
