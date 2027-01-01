// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerTrafficTests: XCTestCase {
    private enum Output: Sendable { case normal, limited, forbidden, partial, duplicate, unavailable }

    private struct Result {
        let value: Overview
        let plan: ServerPollPlan
        var row: InterfaceReading? { value.interfaces?.items?.first }
        var rates: InterfaceCounter.Rates? { row?.rates }
    }

    private func read(_ second: Int, after previous: Result? = nil, forced: Bool = false,
                      stamp: String? = "2026-03-02T00:00:10Z", rx: Int = 11000, tx: Int = 3000,
                      id: String = "n1", result: Output = .normal, other: Bool = false) async throws -> Result {
        let target = try ServerEndpoint(other ? "https://dashboard.invalid:9443" : "https://dashboard.invalid")
        let batch = ServerBatch(previous: previous?.plan ?? ServerPollPlan(), now: .seconds(second), forced: forced)
        let reader = try ServerReader(endpoint: target, key: Data("synthetic".utf8), batch: batch) { request in
            let reply = try await SimulatorServer.reply(request)
            let fields = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            let op = fields?["operationName"] as? String
            if op == "Me", result == .limited {
                let body = #"{"data":{"me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]}]}}}"#
                return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
            }
            guard op == "Network" else { return reply }
            XCTAssertNotEqual(result, .limited)
            let body: String
            switch result {
            case .forbidden: body = #"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#
            case .unavailable: throw ReadFailure.unavailable
            default:
                let time = stamp.map { #","lastUpdated":"\#($0)""# } ?? ""
                let row = #"{"id":"\#(id)","name":"eth2","bytesReceived":"\#(rx)","bytesSent":"\#(tx)"\#(time)}"#
                let rows = result == .duplicate ? row + "," + row : row
                let extra = result == .partial ? #","errors":[{"message":"partial"}]"# : ""
                body = #"{"data":{"info":{"id":"info:lab","networkInterfaces":[]},"metrics":{"network":[\#(rows)]}}\#(extra)}"#
            }
            return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
        }
        let value = try await reader.read()
        return Result(value: value, plan: batch.plan)
    }

    private func start() async throws -> Result {
        try await read(0, stamp: "2026-03-02T00:00:00Z", rx: 1000, tx: 500)
    }

    func testFreshPairAndIntermediateSystemRefreshPreserveRatesUntilNextNetworkReply() async throws {
        let first = try await start()
        XCTAssertNil(first.rates)
        let cached = try await read(5, after: first)
        XCTAssertNil(cached.rates)
        XCTAssertEqual(cached.row?.received, 1000)
        let pair = try await read(10, after: cached)
        XCTAssertEqual(pair.rates, .init(received: 1000, sent: 250))
        let system = try await read(15, after: pair)
        XCTAssertEqual(system.rates, pair.rates)
        let next = try await read(20, after: system, stamp: "2026-03-02T01:00:20+01:00", rx: 11000, tx: 3030)
        XCTAssertEqual(next.rates, .init(received: 0, sent: 3))
    }

    func testForcedReadUsesMeasurementClockAndNeverMixesAddressesOrExpiredPlans() async throws {
        let first = try await start()
        let paired = try await read(1, after: first, forced: true)
        XCTAssertEqual(paired.rates?.received, 1000)
        let other = try await read(1, after: first, forced: true, other: true)
        XCTAssertNil(other.rates)
        let delayed = try await read(61, after: first)
        XCTAssertNil(delayed.rates)
        let backwards = try await read(-1, after: first, forced: true)
        XCTAssertNil(backwards.rates)
    }

    func testResetsReplayedTimesBadCalendarAndReplacedInterfaceDoNotHaveRates() async throws {
        let first = try await start()
        for stamp in [nil, "invalid", "2026-03-02T00:00:00Z", "2026-03-02T00:00:00.499999999Z",
                      "2026-03-01T23:59:58Z", "2026-03-02T00:01:00.000000001Z", "2026-02-30T00:00:10Z"] {
            let item = try await read(10, after: first, stamp: stamp)
            XCTAssertNil(item.rates, String(describing: stamp))
            XCTAssertEqual(item.row?.received, 11000)
        }
        for (incoming, outgoing, name) in [(0, 3000, "n1"), (11000, 0, "n1"), (11000, 3000, "n2")] {
            let item = try await read(10, after: first, rx: incoming, tx: outgoing, id: name)
            XCTAssertNil(item.rates)
        }
        let edge = try await read(10, after: first, stamp: "2026-03-02T00:00:00.5Z")
        XCTAssertEqual(edge.rates?.received, 20000)
        let replay = try await read(11, after: edge, forced: true, stamp: "2026-03-02T00:00:00.5Z")
        XCTAssertNil(replay.rates)
    }

    func testOldOrConflictingTimestampCannotBecomeTheNextBaseline() async throws {
        let first = try await start()
        let pair = try await read(10, after: first)
        for stamp in ["2026-03-02T00:00:05Z", "2026-03-02T00:00:10Z"] {
            let stale = try await read(20, after: pair, stamp: stamp, rx: 12000)
            XCTAssertNil(stale.rates)
            let recovered = try await read(30, after: stale, stamp: "2026-03-02T00:00:30Z", rx: 30000)
            XCTAssertNil(recovered.rates)
            let fresh = try await read(40, after: recovered, stamp: "2026-03-02T00:00:40Z", rx: 50000)
            XCTAssertEqual(fresh.rates?.received, 2000)
        }
    }

    func testFailureDenialAndMalformedSectionsBreakChainAndRequireTwoNewSamples() async throws {
        let first = try await start()
        let pair = try await read(10, after: first)
        for issue in [Output.limited, .forbidden, .partial, .unavailable, .duplicate] {
            let failed = try await read(20, after: pair, result: issue)
            XCTAssertNil(failed.rates)
            if issue == .limited || issue == .forbidden {
                XCTAssertFalse(failed.value.canReadNetwork)
                XCTAssertNil(failed.row)
            } else if issue == .duplicate {
                XCTAssertNil(failed.row)
            } else {
                // The network card carries its own note. CPU and array stay current.
                XCTAssertTrue(failed.plan.failed(.network))
                XCTAssertNotNil(failed.plan.outdated(.network))
                XCTAssertFalse(failed.plan.stale)
                XCTAssertEqual(failed.row?.received, 11000)
                let waiting = try await read(25, after: failed)
                XCTAssertNil(waiting.rates)
            }
            let fresh = try await read(40, after: failed, stamp: "2026-03-02T00:00:40Z", rx: 21000)
            XCTAssertNil(fresh.rates)
            let next = try await read(50, after: fresh, stamp: "2026-03-02T00:00:50Z", rx: 41000)
            XCTAssertEqual(next.rates?.received, 2000)
        }
    }

    func testInvalidOffsetAndNormalizedDatesAreNotMeasurements() async throws {
        let first = try await start()
        for stamp in ["2026-03-02T01:00:10+00:60", "2026-03-01T24:00:10Z",
                      "2026-03-01T23:59:70Z", "2026-02-30T01:00:10+01:00"] {
            let item = try await read(10, after: first, stamp: stamp)
            XCTAssertNil(item.rates, stamp)
        }
    }

    private func saved(_ store: DeviceKeychain) async throws -> ServerAccess {
        let access = ServerAccess(store: store)
        access.select(try ServerEndpoint("https://dashboard.invalid"))
        await access.check(SimulatorServer.probe)?.value
        access.key = "synthetic"
        await access.read(.save("Traffic"))?.value
        return access
    }

    func testInterruptedProbeDoesNotLeaveRateOrUseItsPriorBaseline() async throws {
        let store = DeviceKeychain(profileNamespace: UUID())
        let access = try await saved(store)
        let path = try XCTUnwrap(access.path)
        let source = TrafficSource()
        await access.startUpdates(path, probe: source.probe)?.value
        await access.refresh(path, probe: SimulatorServer.probe)?.value
        XCTAssertEqual(access.value?.interfaces?.items?.first?.rates?.received, 2_000_000)
        await source.failNext()
        await access.refresh(path, probe: SimulatorServer.probe)?.value
        XCTAssertTrue(access.stale)
        XCTAssertNil(access.value?.interfaces?.items?.first?.rates)
        await access.refresh(path, probe: SimulatorServer.probe)?.value
        XCTAssertFalse(access.stale)
        XCTAssertEqual(access.value?.interfaces?.items?.first?.received, 50_420_000)
        XCTAssertNil(access.value?.interfaces?.items?.first?.rates)
        access.reset()
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    func testDelayedCounterCannotPublishAfterCancellationRenameSwitchOrLostPath() async throws {
        for event in ["cancel", "rename", "switch", "path"] {
            let store = DeviceKeychain(profileNamespace: UUID())
            let access = try await saved(store)
            let path = try XCTUnwrap(access.path)
            let profile = try XCTUnwrap(access.selected)
            let source = TrafficSource()
            await access.startUpdates(path, probe: source.probe)?.value
            await source.holdNext()
            let work = try XCTUnwrap(access.refresh(path, probe: SimulatorServer.probe))
            await source.waitForNetwork()
            switch event {
            case "cancel": work.cancel()
            case "rename": _ = try await store.rename(profile, to: "Another")
            case "switch": access.select(try ServerEndpoint("https://lab.invalid"))
            default: access.networkChanged(path)
            }
            await source.release()
            await work.value
            XCTAssertNil(access.updatesID, event)
            if event == "cancel" {
                XCTAssertEqual(access.value?.interfaces?.items?.first?.received, 420000)
                XCTAssertNil(access.value?.interfaces?.items?.first?.rates)
            } else {
                XCTAssertNil(access.value, event)
            }
            if event == "rename" { XCTAssertEqual(access.issue, .changed) }
            if event == "path" { XCTAssertEqual(access.failure, .connectionLost) }
            access.reset()
            for row in try await store.profiles() { try await store.removeProfile(row) }
        }
    }

    func testStopRestartAndNetworkLossInvalidateRatesEvenAtSameAddress() async throws {
        let store = DeviceKeychain(profileNamespace: UUID())
        let access = try await saved(store)
        let path = try XCTUnwrap(access.path)
        let probe = SimulatorServer.UpdateFixture()
        await access.startUpdates(path, probe: probe.probe)?.value
        XCTAssertNil(access.value?.interfaces?.items?.first?.rates)
        await access.refresh(path, probe: SimulatorServer.probe)?.value
        XCTAssertEqual(access.value?.interfaces?.items?.first?.rates?.received, 2_000_000)
        let run = try XCTUnwrap(access.updatesID)
        access.stopUpdates(run)
        XCTAssertNil(access.value?.interfaces?.items?.first?.rates)
        await access.startUpdates(path, probe: probe.probe)?.value
        XCTAssertEqual(access.value?.interfaces?.items?.first?.received, 50_420_000)
        XCTAssertNil(access.value?.interfaces?.items?.first?.rates)
        access.networkChanged(path)
        XCTAssertNil(access.value)
        XCTAssertNil(access.updatesID)
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }
}

private actor TrafficSource {
    private let fixture = SimulatorServer.UpdateFixture()
    private var failing = false
    private var holding = false
    private var gate: CheckedContinuation<Void, Never>?

    func failNext() { failing = true }
    func holdNext() { holding = true }

    func probe(_ target: ServerEndpoint, _ expected: ServerCertificate?) async throws -> ProbeResult {
        if failing { failing = false; throw ReadFailure.unavailable }
        let result = try await fixture.probe(target, expected: expected)
        guard holding, case .ready(let channel) = result else { return result }
        holding = false
        return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
            let reply = try await channel.transfer(request)
            let fields = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            if fields?["operationName"] as? String == "Network" { await self.pause() }
            return reply
        }))
    }

    func waitForNetwork() async {
        for _ in 0..<500 {
            if gate != nil { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("No pending network section")
    }

    private func pause() async { await withCheckedContinuation { gate = $0 } }
    func release() { gate?.resume(); gate = nil }
}
#endif
