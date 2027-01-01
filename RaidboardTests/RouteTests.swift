// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
import Network
import os
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
final class RouteEvents: Sendable {
    private let send = OSAllocatedUnfairLock(initialState: (@Sendable (PathObservation) -> Void)?.none)
    var source: ServerPathWatch.Source {
        ServerPathWatch.observing { [send] sink in
            send.withLock { $0 = sink }
            return { send.withLock { $0 = nil } }
        }
    }
    func emit(_ ip: UInt8 = 12, interface: String = "en0", gateway: String = "10.1.1.1", cell: Bool = false,
              usable: Bool = true) {
        let route = ServerRoute(interface: interface, index: 4, source: Data([10,1,1,ip]),
                                mask: Data([255,255,255,0]), gateways: [.hostPort(host: .init(gateway), port: 1)])
        let sink = send.withLock { $0 }
        sink?(PathObservation(route: usable ? route : nil, cellularAvailable: cell, expensive: cell))
    }
}

@MainActor
final class RouteTests: XCTestCase {
    func testDuplicatesAndCellularDuringProbeApprovalLoginAndRead() async throws {
        for delay in [1, 5, 10, 20] {
            let events = RouteEvents()
            let access = ServerAccess(observe: events.source)
            let endpoint = try ServerEndpoint("https://192.168.10.12:5443")
            access.select(endpoint)
            let check = try XCTUnwrap(access.check { target, expected in
                try await Task.sleep(for: .milliseconds(delay))
                events.emit(cell: true)
                return try await SimulatorServer.probe(target, expected: expected)
            })
            events.emit()
            await check.value
            events.emit()
            let review = try XCTUnwrap(access.review)
            access.compared = true
            await access.approve(review) { target, expected in
                events.emit()
                events.emit(cell: true)
                let result = try await SimulatorServer.probe(target, expected: expected)
                guard case .ready(let verified) = result else { throw ReadFailure.invalid }
                return .ready(VerifiedServer(certificate: verified.certificate, transfer: { request in
                    events.emit()
                    return try await verified.transfer(request)
                }))
            }?.value
            let login = try XCTUnwrap(access.beginLogin())
            events.emit(cell: true)
            events.emit()
            access.endLogin(login, callback: URL(string: login.redirect + "?state=\(login.state)&api_key=synthetic"))
            await access.read()?.value
            XCTAssertEqual(access.value?.name, "Test Lab")
            XCTAssertNil(access.failure)
            events.emit(13)
            for _ in 0..<100 where access.value != nil { await Task.yield() }
            XCTAssertNil(access.value)
            XCTAssertEqual(access.failure, .connectionLost)
        }
    }

    func testChangeOfLocalAddressGatewayInterfaceOrReachabilityRevokesLoginBeforeCallback() async throws {
        for action in 0...3 {
            let events = RouteEvents()
            let access = ServerAccess(observe: events.source)
            access.select(try ServerEndpoint("https://lab.invalid"))
            let check = try XCTUnwrap(access.check(SimulatorServer.probe))
            events.emit()
            await check.value
            let login = try XCTUnwrap(access.beginLogin())
            switch action {
            case 0: events.emit(25)
            case 1: events.emit(interface: "utun4")
            case 2: events.emit(gateway: "10.1.1.2")
            default: events.emit(usable: false)
            }
            access.endLogin(login, callback: URL(string: login.redirect + "?state=\(login.state)&api_key=synthetic"))
            XCTAssertTrue(access.key.isEmpty)
            XCTAssertNil(access.read())
            XCTAssertNil(access.verified)
            XCTAssertEqual(access.diagnosis?.label, "PATH-LOGIN")
        }
    }

    func testWaitingCanRecoverAndTerminalFailureWins() {
        var connection = ConnectionProgress()
        connection.record(.waiting(.posix(.ENETDOWN)))
        XCTAssertNil(connection.terminal)
        connection.record(.waiting(.posix(.ETIMEDOUT)))
        let timeout = connection.failure(at: .connect)
        XCTAssertEqual(timeout.stage, .connect)
        XCTAssertEqual(timeout.code, Int(ETIMEDOUT))
        XCTAssertTrue(timeout.label.contains("TIMEOUT"))
        connection.record(.ready)
        XCTAssertTrue(connection.ready)
        XCTAssertNil(connection.failure(at: .request).code)
        connection.record(.waiting(.posix(.ENETUNREACH)))
        let receipt = connection.failure(at: .receive)
        XCTAssertEqual(receipt.stage, .receive)
        XCTAssertEqual(receipt.code, Int(ENETUNREACH))
        connection.record(.failed(.posix(.ECONNREFUSED)))
        connection.record(.cancelled)
        XCTAssertEqual(connection.failure(at: .receive).code, Int(ECONNREFUSED))
        XCTAssertNotNil(connection.terminal)
    }

    func testWebDiagnosticsDoNotReflectErrorContentsOrCallbackSecrets() {
        let error = URLError(.appTransportSecurityRequiresSecureConnection,
                             userInfo: [NSLocalizedDescriptionKey: "PIN: synthetic",
                                        NSURLErrorFailingURLStringErrorKey: "https://example.invalid/?api_key=private"])
        let diagnosis = ConnectionDiagnostic.web(error)
        XCTAssertEqual(diagnosis.label, "WEB-ATS (-1022)")
        XCTAssertFalse(String(describing: diagnosis).contains("synthetic"))
        XCTAssertFalse(String(describing: diagnosis).contains("private"))
    }
}
#endif
