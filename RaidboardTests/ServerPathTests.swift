// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
import os
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerPathTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())

    private func profile() async throws -> SavedServer {
        let session = ServerAccess(store: store)
        session.select(try ServerEndpoint("https://lab.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "synthetic"
        await session.read(.save("Home"))?.value
        let first = try XCTUnwrap(session.selected)
        try session.prepareAlternate(first, target: ServerEndpoint("https://vpn.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "remote-test"
        await session.read(.attach)?.value
        return try XCTUnwrap(session.selected)
    }

    func testCancelledOrTimedOutBeforeBaselineNeverStartsProbe() async throws {
        for cancel in [true, false] {
            let feed = PathFeed()
            let access = ServerAccess(store: store, observe: feed.source, pathTimeout: .milliseconds(90))
            access.select(try ServerEndpoint("https://lab.invalid"))
            let task = try XCTUnwrap(access.check { _, _ in
                XCTFail("Probe started without initial path")
                throw ReadFailure.invalid
            })
            try await Task.sleep(for: .milliseconds(10))
            if cancel { access.cancel(try XCTUnwrap(access.attempt)) }
            await task.value
            feed.send(0)
            XCTAssertNil(access.path)
            XCTAssertNil(access.verified)
            XCTAssertNil(access.attempt)
            XCTAssertTrue(access.key.isEmpty)
            XCTAssertEqual(access.failure, cancel ? nil : .connectionLost)
            XCTAssertEqual(feed.stops, [0])
        }
    }

    func testSecondEventBeforeMainActorDeliveryInvalidatesKeyAndLogin() async throws {
        let feed = PathFeed()
        let access = ServerAccess(store: store, observe: feed.source)
        access.select(try ServerEndpoint("https://lab.invalid"))
        let first = try XCTUnwrap(access.check(SimulatorServer.probe))
        feed.send(0)
        await first.value
        let login = try XCTUnwrap(access.beginLogin())
        feed.send(0)
        access.endLogin(login, callback: URL(string: login.redirect + "?state=\(login.state)&api_key=synthetic"))
        XCTAssertNil(access.login)
        XCTAssertTrue(access.key.isEmpty)
        XCTAssertEqual(access.failure, .connectionLost)
        let second = try XCTUnwrap(access.check(SimulatorServer.probe))
        feed.send(1)
        await second.value
        feed.send(0)
        XCTAssertNotNil(access.verified)
        access.key = "synthetic"
        feed.send(1)
        XCTAssertNil(access.read())
        XCTAssertNil(access.verified)
        XCTAssertNil(access.value)
        XCTAssertTrue(access.key.isEmpty)
        XCTAssertEqual(feed.stops, [0, 1])
    }

    func testSameTransportUpdateClosesOpenCertificatePrompt() async throws {
        let feed = PathFeed()
        let access = ServerAccess(store: store, observe: feed.source)
        access.select(try ServerEndpoint("https://private.invalid"))
        let task = try XCTUnwrap(access.check(SimulatorServer.probe))
        feed.send(0)
        await task.value
        let prompt = try XCTUnwrap(access.review)
        access.compared = true
        feed.send(0)
        XCTAssertNil(access.approve(prompt, probe: SimulatorServer.probe))
        XCTAssertNil(access.review)
        XCTAssertFalse(access.compared)
        XCTAssertNil(access.path)
    }

    func testNewEventInsideFirstTransferStopsNextRequestAndClearsDashboard() async throws {
        let saved = try await profile()
        let feed = PathFeed()
        let access = ServerAccess(store: store, observe: feed.source)
        try access.choose(saved)
        let task = try XCTUnwrap(access.check(SimulatorServer.probe))
        feed.send(0)
        await task.value
        await access.read(.saved)?.value
        XCTAssertEqual(access.value?.name, "Test Lab")
        let path = try XCTUnwrap(access.path)
        let refreshed = try XCTUnwrap(access.refresh(path) { target, expected in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: expected) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                XCTAssertTrue(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("Identity"))
                let reply = try await channel.transfer(request)
                feed.send(1)
                return reply
            }))
        })
        XCTAssertNil(access.value)
        feed.send(0)
        feed.send(1)
        await refreshed.value
        XCTAssertNil(access.value)
        XCTAssertNil(access.verified)
        XCTAssertNil(access.path)
        XCTAssertEqual(access.failure, .connectionLost)
        let offer = try XCTUnwrap(access.otherAddress)
        XCTAssertEqual(offer.origin, "https://vpn.invalid")
        access.chooseOther(offer)
        XCTAssertEqual(access.endpoint?.url.host, "vpn.invalid")
        XCTAssertNil(access.attempt)
        XCTAssertNil(access.path)
        XCTAssertNil(access.read(.saved))
        XCTAssertNil(access.otherAddress)
        try await store.removeProfile(saved)
    }

    func testOfferIsScopedToCurrentFailureAndNeverBypassesTrustOrDeniedReads() async throws {
        let saved = try await profile()
        let access = ServerAccess(store: store)
        try access.choose(saved, alternate: true)
        await access.check { _, _ in throw ReadFailure.resolution }?.value
        let stale = try XCTUnwrap(access.otherAddress)
        XCTAssertEqual(stale.origin, saved.origin)
        for reason in [ReadFailure.denied, .identity, .invalid, .tls, .tlsName, .tlsDate, .tlsIssuer, .tlsUsage, .tlsPeriod, .certificateChanged] {
            try access.choose(saved, alternate: true)
            await access.check { _, _ in throw reason }?.value
            XCTAssertNil(access.otherAddress)
            access.chooseOther(stale)
            XCTAssertTrue(access.usingAlternate)
            XCTAssertEqual(access.failure, reason)
        }
        try access.choose(saved, alternate: true)
        await access.check { _, _ in throw ReadFailure.connectionLost }?.value
        let fresh = try XCTUnwrap(access.otherAddress)
        XCTAssertNotEqual(fresh, stale)
        access.chooseOther(stale)
        XCTAssertEqual(access.otherAddress, fresh)
        access.chooseOther(fresh)
        XCTAssertFalse(access.usingAlternate)
        XCTAssertNil(access.verified)
        await access.check { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { _ in throw ReadFailure.denied }))
        }?.value
        await access.read(.saved)?.value
        XCTAssertNil(access.otherAddress)
        XCTAssertEqual(access.failure, .denied)
        access.networkChanged(try XCTUnwrap(access.path))
        XCTAssertNil(access.otherAddress)
        try await store.removeProfile(saved)
    }

    func testLatePathAndSavedKeyCannotOutliveSameAddressRestart() async throws {
        let saved = try await profile()
        let feed = PathFeed()
        let vault = LockedProfiles(delay: true)
        let access = ServerAccess(store: vault, observe: feed.source)
        try access.choose(saved)
        let first = try XCTUnwrap(access.check { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { _ in
                XCTFail("Old lookup issued an authenticated request")
                throw ReadFailure.denied
            }))
        })
        feed.send(0)
        await first.value
        let delayed = try XCTUnwrap(access.read(.saved))
        await vault.waitForLookup()
        feed.send(0)
        for _ in 0..<100 where access.failure == nil { await Task.yield() }
        XCTAssertEqual(access.failure, .connectionLost)
        let retry = try XCTUnwrap(access.check(SimulatorServer.probe))
        feed.send(1)
        await retry.value
        feed.send(0)
        await vault.release()
        await delayed.value
        XCTAssertNotNil(access.verified)
        XCTAssertNil(access.value)
        XCTAssertNil(access.failure)
        XCTAssertNil(access.otherAddress)
        access.reset()
        XCTAssertEqual(feed.stops, [0, 1])
        try await store.removeProfile(saved)
    }
}

private final class PathFeed: Sendable {
    private struct State: Sendable {
        var callbacks: [@Sendable () -> Void] = []
        var stops: [Int] = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    var stops: [Int] { state.withLock { $0.stops } }
    func source(_ callback: @escaping @Sendable () -> Void) -> @Sendable () -> Void {
        let index = state.withLock { $0.callbacks.append(callback); return $0.callbacks.count - 1 }
        return { [state] in state.withLock { $0.stops.append(index) } }
    }
    func send(_ index: Int) {
        let callback = state.withLock { $0.callbacks.indices.contains(index) ? $0.callbacks[index] : nil }
        guard let callback else { XCTFail("Missing path monitor"); return }
        callback()
    }
}
#endif
