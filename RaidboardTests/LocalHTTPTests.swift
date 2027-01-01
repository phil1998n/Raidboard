// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class LocalHTTPTests: XCTestCase {
    private let origin = "http://192.168.10.17:8080"

    func testOnlyExplicitPrivateLiteralsWithCanonicalPorts() throws {
        for s in ["10.0.0.1", "[fd00::2]", "10.0.0.0", "10.0.0.255", "172.16.0.1", "172.31.254.1", "192.168.10.17:8080",
                  "100.64.0.2:1", "100.127.255.22:65535"] {
            let item = try XCTUnwrap(try? LANAddress("http://" + s), s)
            XCTAssertEqual(item.origin, "http://" + s)
            XCTAssertEqual(item.endpoint.url.absoluteString, item.origin + "/graphql")
            XCTAssertThrowsError(try ServerEndpoint(item.origin))
        }
        for bad in ["http://nas.local", "http://mixed.invalid", "http://rebind.invalid",
                    "http://127.0.0.1", "http://[::1]", "http://[::ffff:10.0.0.1]",
                    "http://169.254.1.1", "http://192.0.2.1", "http://100.128.0.1", "http://100.63.255.2",
                    "http://172.15.255.1", "http://172.32.0.1", "http://0.0.0.0", "http://224.0.0.1",
                    "http://10.1", "http://167772161", "http://010.0.0.1", "http://0xa.0.0.1",
                    "http://10.0.0.1:0", "http://10.0.0.1:080", "http://10.0.0.1:65536",
                    "10.0.0.1", "https://10.0.0.1", "http://user@10.0.0.1", origin + "/x", origin + "?a=2",
                    origin + "#x", origin + "\r\n", origin + ".invalid"] {
            XCTAssertThrowsError(try LANAddress(bad), bad)
        }
    }

    func testDifferentPeerPortOrRouteCannotReceiveKeyAndCGNATNeedsTunnel() throws {
        let address = try LANAddress(origin)
        XCTAssertTrue(address.permits(peer: "192.168.10.17", port: 8080, interface: "en0"))
        XCTAssertTrue(address.permits(peer: "192.168.10.17", port: 8080, interface: "utun3"))
        for iface in ["lo0", "pdp_ip0", "en", "en0:1", "awdl0"] {
            XCTAssertFalse(address.permits(peer: "192.168.10.17", port: 8080, interface: iface))
        }
        XCTAssertFalse(address.permits(peer: "192.168.10.18", port: 8080, interface: "en0"))
        XCTAssertFalse(address.permits(peer: "203.0.113.1", port: 8080, interface: "en0"))
        XCTAssertFalse(address.permits(peer: "192.168.10.17", port: 80, interface: "en0"))
        let tunnel = try LANAddress("http://100.64.0.5")
        XCTAssertFalse(tunnel.permits(peer: tunnel.ip, port: 80, interface: "en0"))
        XCTAssertTrue(tunnel.permits(peer: tunnel.ip, port: 80, interface: "utun2"))
    }

    func testHTTPAuthorityUsesPort80AndCannotBecomeAnAlternateProfileRoute() throws {
        let local = try LANAddress("http://192.168.10.17").endpoint
        XCTAssertTrue(local.sameAuthority(as: try LANAddress("http://192.168.10.17:80").endpoint))
        XCTAssertFalse(local.sameAuthority(as: try LANAddress("http://192.168.10.17:443").endpoint))
        let https = try ServerEndpoint("https://lab.invalid")
        let cert = ServerCertificate(endpoint: https, fingerprint: String(repeating: "AB:", count: 31) + "AB",
                                     expiry: .distantFuture, system: true)
        let profile = try SavedServer(name: "Lab", certificate: cert, identity: .init(id: "1", hostname: "Tower"))
        let access = ServerAccess(store: DeviceKeychain(profileNamespace: UUID()))
        XCTAssertThrowsError(try access.prepareAlternate(profile, target: local))
        XCTAssertNil(access.endpoint)
        XCTAssertNil(access.linking)
    }

    func testNeverPromotesHTTPToWebLoginProfileOrHTTPS() async throws {
        let target = try LANAddress(origin)
        let cert = ServerCertificate(endpoint: target.endpoint, fingerprint: String(repeating: "AB:", count: 31) + "AB",
                                     expiry: .distantFuture, system: true)
        XCTAssertThrowsError(try ServerLogin(certificate: cert))
        XCTAssertThrowsError(try SavedServer(name: "Local", certificate: cert, identity: .init(id: "1", hostname: "Tower")))
        let access = ServerAccess(store: DeviceKeychain(profileNamespace: UUID()))
        access.select(target.endpoint)
        await access.check { _, _ in XCTFail("No HTTPS path for a cleartext origin"); throw ReadFailure.invalid }?.value
        XCTAssertNil(access.verified)
        XCTAssertNil(access.review)
    }

    func testAmbiguousHeadersExtraDataRedirectOversizeAndTruncatedChunkRejected() throws {
        let type = "Content-Type: application/json; charset=utf-8\r\n"
        func parse(_ raw: String) throws -> Data {
            var bytes = Data(raw.utf8)
            return try LANResponse.read(limit: 30) {
                guard !bytes.isEmpty else { throw ReadFailure.unavailable }
                return Data([bytes.removeFirst()])
            }.data
        }
        let ok = "HTTP/1.1 200 OK\r\n" + type
        XCTAssertEqual(try parse(ok + "Content-Length: 2\r\n\r\n{}"), Data("{}".utf8))
        XCTAssertEqual(try parse(ok + "Transfer-Encoding: chunked\r\n\r\n1\r\n{\r\n1\r\n}\r\n0\r\n\r\n"), Data("{}".utf8))
        for bad in ["Content-Length: 2\r\nContent-Length: 2", "Content-Length: -1", "Content-Length: 32",
                    "Transfer-Encoding: chunked\r\nContent-Length: 2", "Content-Encoding: gzip\r\nContent-Length: 2",
                    "Content-Length: 2\r\nContent-Type: text/html", "Content-Length : 2", "Content-Length: 2\r\n X: y",
                    "Transfer-Encoding: chunked", "Content-Length: 3", "Connection: close"] {
            XCTAssertThrowsError(try parse(ok + bad + "\r\n\r\n{}"), bad)
        }
        for body in ["1\r\n{\r\n0\r\n", "fffffffffffffffff\r\n", "2\r\n{}xx0\r\n\r\n", "0\r\nX: y\r\n\r\n"] {
            XCTAssertThrowsError(try parse(ok + "Transfer-Encoding: chunked\r\n\r\n" + body))
        }
        XCTAssertThrowsError(try parse("HTTP/1.1 307 Redirect\r\nLocation: http://10.0.0.9\r\n" + type + "Content-Length: 2\r\n\r\n{}"))
        XCTAssertThrowsError(try LANResponse.read(limit: 30) { Data((ok + "Content-Length: 2\r\n\r\n{}extra").utf8) })
    }

    func testSameRoutePreservesHTTPConsentAndChangedRouteBlocksEverySend() async throws {
        let events = RouteEvents()
        let log = LocalFixture()
        let flow = LANFlow(try LANAddress(origin), observe: events.source, open: { _ in log })
        let first = try XCTUnwrap(flow.check())
        events.emit()
        await first.value
        flow.key = "synthetic"
        let prompt = try XCTUnwrap(flow.requestConsent())
        events.emit(cell: true)
        events.emit()
        XCTAssertTrue(flow.canRead)
        XCTAssertEqual(flow.consent, prompt)
        flow.decline(prompt)
        let next = try XCTUnwrap(flow.requestConsent())
        events.emit(usable: false)
        XCTAssertNil(flow.read(next))
        let operations = await log.operations
        XCTAssertEqual(operations, ["probe"])
    }

    func testSessionReprobesBeforeEveryReadAndInvalidatesPriorPrompts() async throws {
        let log = LocalFixture()
        let flow = LANFlow(try LANAddress(origin), open: { _ in log })
        await flow.check()?.value
        flow.key = "synthetic"
        let prompt = try XCTUnwrap(flow.requestConsent(keep: true))
        await flow.read(prompt)?.value
        XCTAssertTrue(flow.key.isEmpty)
        XCTAssertTrue(flow.canRefresh)
        let cancel = try XCTUnwrap(flow.requestRefresh())
        flow.decline(cancel)
        XCTAssertNil(flow.read(cancel))
        let next = try XCTUnwrap(flow.requestRefresh())
        XCTAssertNil(flow.read(prompt))
        let task = try XCTUnwrap(flow.read(next))
        XCTAssertNil(flow.read(next))
        XCTAssertNil(flow.requestRefresh())
        await task.value
        let cycle = ["probe", "Identity", "Me", "System", "Array", "VirtualMachines"]
        let operations = await log.operations
        XCTAssertEqual(operations, ["probe"] + cycle + cycle)
        let stale = try XCTUnwrap(flow.requestRefresh())
        flow.reset()
        await flow.check()?.value
        XCTAssertNil(flow.read(stale))
        XCTAssertNil(flow.requestRefresh())
        XCTAssertTrue(flow.key.isEmpty)
        XCTAssertNil(flow.value)
    }

    func testSecondAnonymousProbeRedirectOrDifferentIdentityOrLostRightsEndsSession() async throws {
        for fault in [LocalFixture.Fault.redirect, .other, .bad, .substitute, .denied] {
            let log = LocalFixture()
            let flow = LANFlow(try LANAddress(origin), open: { _ in log })
            await flow.check()?.value
            flow.key = "synthetic"
            await flow.read(try XCTUnwrap(flow.requestConsent(keep: true)))?.value
            let refresh = try XCTUnwrap(flow.requestRefresh())
            await log.change(fault)
            await flow.read(refresh)?.value
            let calls = await log.operations
            XCTAssertEqual(Array(calls.dropFirst(7)), fault == .substitute || fault == .denied
                           ? ["probe", "Identity"] : ["probe"])
            XCTAssertNil(flow.value)
            XCTAssertFalse(flow.canRefresh)
            XCTAssertNil(flow.requestRefresh())
            XCTAssertNotNil(flow.failure)
        }
    }

    func testRefreshLateReplyCannotRestoreCredentialsAfterCancelOrSwitch() async throws {
        for loss in [true, false] {
            let log = LocalFixture()
            let flow = LANFlow(try LANAddress(origin), open: { _ in log })
            await flow.check()?.value
            flow.key = "synthetic"
            await flow.read(try XCTUnwrap(flow.requestConsent(keep: true)))?.value
            let refresh = try XCTUnwrap(flow.requestRefresh())
            await log.change(.slow)
            let task = try XCTUnwrap(flow.read(refresh))
            await log.wait()
            if loss { flow.simulateLoss() } else { flow.reset(); await flow.check()?.value }
            await log.release()
            await task.value
            XCTAssertNil(flow.read(refresh))
            XCTAssertNil(flow.value)
            XCTAssertFalse(flow.canRefresh)
            XCTAssertTrue(flow.key.isEmpty)
            XCTAssertEqual(flow.ready, !loss)
        }
    }

    func testPinReviewCannotChangeAddressOrUseInvalidOrReplacedDigest() async throws {
        let log = LocalFixture()
        let target = try LANAddress(pinned: "https://10.2.3.4:9443")
        let digest = String(repeating: "AB", count: 32)
        let flow = LANFlow(target, openPinned: { pin in
            XCTAssertEqual(pin.target, target)
            return log
        })
        XCTAssertNil(flow.check())
        flow.fingerprint = digest
        await flow.check()?.value
        flow.key = "synthetic"
        XCTAssertNil(flow.requestConsent())
        let old = try XCTUnwrap(flow.requestConsent(keep: true))
        flow.fingerprint = String(repeating: "CD", count: 32)
        XCTAssertNil(flow.read(old))
        XCTAssertTrue(flow.key.isEmpty)
        XCTAssertFalse(flow.ready)
        let after = await log.operations
        XCTAssertEqual(after, ["probe"])
    }

    func testAnonymousProbeAndExplicitSingleUseConsent() async throws {
        let target = try LANAddress(origin)
        let log = LocalFixture()
        let flow = LANFlow(target, open: { _ in log })
        XCTAssertNil(flow.requestConsent())
        await flow.check()?.value
        XCTAssertTrue(flow.ready)
        flow.key = "synthetic"
        let old = try XCTUnwrap(flow.requestConsent())
        flow.decline(old)
        XCTAssertNil(flow.read(old))
        let pending = try XCTUnwrap(flow.requestConsent())
        flow.key = "changed"
        XCTAssertNil(flow.read(pending))
        let before = await log.operations
        XCTAssertEqual(before, ["probe"])
        flow.key = "synthetic"
        let consent = try XCTUnwrap(flow.requestConsent())
        let work = try XCTUnwrap(flow.read(consent))
        XCTAssertTrue(flow.key.isEmpty)
        XCTAssertNil(flow.read(consent))
        await work.value
        XCTAssertEqual(flow.value?.free, 2_000_000_000_000)
        let after = await log.operations
        XCTAssertEqual(after, ["probe", "Identity", "Me", "System", "Array", "VirtualMachines"])
        XCTAssertNil(flow.read(consent))
        flow.reset()
        XCTAssertNil(flow.value)
    }

    func testProbeRejectsRedirectDifferentOriginAndMalformedDataWithoutKey() async throws {
        for fault in [LocalFixture.Fault.redirect, .other, .bad] {
            let log = LocalFixture(fault)
            let flow = LANFlow(try LANAddress(origin), open: { _ in log })
            await flow.check()?.value
            XCTAssertFalse(flow.ready)
            XCTAssertNotNil(flow.failure)
            XCTAssertNil(flow.requestConsent())
            let operations = await log.operations
            XCTAssertEqual(operations, ["probe"])
        }
    }

    func testRevocationIdentityChangeOrRedirectInterruptRead() async throws {
        for fault in [LocalFixture.Fault.denied, .identity, .moved] {
            let log = LocalFixture(fault)
            let flow = LANFlow(try LANAddress(origin), open: { _ in log })
            await flow.check()?.value
            flow.key = "synthetic"
            let consent = try XCTUnwrap(flow.requestConsent())
            await flow.read(consent)?.value
            XCTAssertNil(flow.value)
            XCTAssertNotNil(flow.failure)
            XCTAssertTrue(flow.key.isEmpty)
            XCTAssertFalse(flow.ready)
            XCTAssertNil(flow.read(consent))
            let operations = await log.operations
            XCTAssertFalse(operations.contains("Array"))
        }
    }

    func testBrokenWireDuringOptionalReadInvalidatesEntireSession() async throws {
        let log = LocalFixture(.wire)
        let flow = LANFlow(try LANAddress(origin), open: { _ in log })
        await flow.check()?.value
        flow.key = "synthetic"
        await flow.read(try XCTUnwrap(flow.requestConsent()))?.value
        XCTAssertNil(flow.value)
        XCTAssertEqual(flow.failure, .connectionLost)
        let calls = await log.operations
        XCTAssertEqual(calls, ["probe", "Identity", "Me", "System", "Array", "VirtualMachines"])
    }

    func testNetworkChangeRevokesPendingConsentBeforeAnyCredential() async throws {
        let log = LocalFixture()
        let flow = LANFlow(try LANAddress(origin), open: { _ in log })
        await flow.check()?.value
        flow.key = "synthetic"
        let consent = try XCTUnwrap(flow.requestConsent())
        flow.simulateLoss()
        XCTAssertNil(flow.read(consent))
        for _ in 0..<20 where flow.ready { await Task.yield() }
        XCTAssertFalse(flow.ready)
        XCTAssertTrue(flow.key.isEmpty)
        let operations = await log.operations
        XCTAssertEqual(operations, ["probe"])
    }

    func testCancellationAndNetworkLossDropDelayedRepliesAndAllLaterRequests() async throws {
        for event in ["reset", "lost", "cancel"] {
            let log = LocalFixture(.slow)
            let flow = LANFlow(try LANAddress(origin), open: { _ in log })
            await flow.check()?.value
            flow.key = "synthetic"
            let consent = try XCTUnwrap(flow.requestConsent())
            let task = try XCTUnwrap(flow.read(consent))
            await log.wait()
            if event == "lost" { flow.simulateLoss() }
            else if event == "reset" { flow.reset() }
            else { task.cancel() }
            await log.release()
            await task.value
            XCTAssertNil(flow.value)
            XCTAssertFalse(flow.busy)
            XCTAssertFalse(flow.ready)
            XCTAssertTrue(flow.key.isEmpty)
            XCTAssertNil(flow.read(consent))
            let operations = await log.operations
            XCTAssertEqual(operations, ["probe", "Identity"])
        }
    }
}

private actor LocalFixture: LANExchange {
    enum Fault { case ok, redirect, other, bad, denied, identity, moved, slow, wire, substitute }
    var fault: Fault
    func change(_ value: Fault) { fault = value }
    private var gate: CheckedContinuation<Void, Never>?
    private(set) var operations: [String] = []
    init(_ fault: Fault = .ok) { self.fault = fault }
    nonisolated func close() {}

    func post(_ request: URLRequest, watch: ServerPathWatch) async throws -> ServerReply {
        let fields = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        let op = fields?["operationName"] as? String ?? "probe"
        operations.append(op)
        let url = try XCTUnwrap(request.url)
        if op == "probe" {
            XCTAssertNil(request.value(forHTTPHeaderField: "x-api-key"))
            let other = URL(string: "http://10.0.0.1/graphql")!
            let data = fault == .bad ? "{}" : #"{"data":{"__typename":"Query"}}"#
            return ServerReply(url: fault == .other ? other : url, status: fault == .redirect ? 302 : 200,
                               mime: "application/json", data: Data(data.utf8))
        }
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "synthetic")
        if fault == .wire && op == "VirtualMachines" { throw ReadFailure.invalid }
        if fault == .slow { await withCheckedContinuation { gate = $0 } }
        if fault == .denied { throw ReadFailure.denied }
        var copy = request
        copy.url = URL(string: "https://lab.invalid/graphql")
        let reply = try await SimulatorServer.reply(copy)
        var body = String(decoding: reply.data, as: UTF8.self)
        if fault == .substitute || (fault == .identity && op == "System") { body = body.replacingOccurrences(of: "info:local", with: "another") }
        return ServerReply(url: url, status: fault == .moved ? 307 : 200, mime: reply.mime, data: Data(body.utf8))
    }
    func wait() async {
        for _ in 0..<500 {
            if gate != nil { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("No pending read")
    }
    func release() { gate?.resume(); gate = nil }
}
#endif
