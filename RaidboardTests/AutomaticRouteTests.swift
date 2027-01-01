// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
import os
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
private actor RouteLab {
    var hosts = [String]()
    var unavailable: Set<String> = []
    func drop(_ hosts: Set<String>) { unavailable = hosts }
    func probe(_ endpoint: ServerEndpoint, _ pin: ServerCertificate?) async throws -> ProbeResult {
        let host = endpoint.url.host ?? ""
        hosts.append(host)
        if unavailable.contains(host) { throw ReadFailure.resolution }
        return try await SimulatorServer.probe(endpoint, expected: pin)
    }
}

@MainActor
final class AutomaticRouteTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())
    private let lab = RouteLab()
    private func setup(_ home: String = "lab.invalid", badPin: Bool = false) async throws -> SavedServer {
        let first = ServerCertificate(endpoint: try ServerEndpoint("https://" + home),
            fingerprint: String(repeating: "E9:A5:8B:32:", count: 7) + (badPin ? "AB:B7:67:12" : "AB:B7:67:11"),
            expiry: .distantFuture, system: true)
        let remote = ServerCertificate(endpoint: try ServerEndpoint("https://vpn.invalid"),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let saved = try SavedServer(name: "Work", certificate: first, identity: .init(id: "info:local", hostname: "Test Lab"))
        try await store.write(saved, key: Data("synthetic".utf8), replacing: nil)
        return try await store.changeAlternate(saved, .attach(remote, Data("remote-test".utf8)))
    }

    private func route(_ saved: SavedServer) -> AutomaticRoute {
        AutomaticRoute(saved, store: store, probe: lab.probe, source: { _ in ServerPathWatch.immediate })
    }

    override func tearDown() async throws {
        for profile in try await store.profiles() { try await store.removeProfile(profile) }
    }

    func testUnavailableHomeUsesOtherKeyAndSticksOnlyForThisNetwork() async throws {
        let saved = try await setup()
        let chooser = route(saved)
        await lab.drop(["lab.invalid"])
        let remote = try await chooser.read()
        XCTAssertTrue(remote.target.alternate)
        XCTAssertEqual(remote.snapshot.endpoint, try saved.target(alternate: true))
        await lab.drop([])
        let second = try await chooser.read()
        XCTAssertTrue(second.target.alternate)
        second.watch.signal()
        let home = try await chooser.read()
        XCTAssertFalse(home.target.alternate)
        XCTAssertNotEqual(home.snapshot.value.free, remote.snapshot.value.free)
        let events = await lab.hosts
        XCTAssertEqual(events, ["lab.invalid","vpn.invalid","vpn.invalid","lab.invalid"])
    }

    func testFailureOnPreferredRemoteReturnsToHomeWithoutLoop() async throws {
        let chooser = route(try await setup())
        await lab.drop(["lab.invalid"])
        _ = try await chooser.read()
        await lab.drop(["vpn.invalid"])
        let result = try await chooser.read()
        XCTAssertFalse(result.target.alternate)
        await lab.drop(["lab.invalid","vpn.invalid"])
        do { _ = try await chooser.read(); XCTFail() } catch ReadFailure.resolution {}
        let events = await lab.hosts
        XCTAssertEqual(events, ["lab.invalid","vpn.invalid","vpn.invalid","lab.invalid","lab.invalid","vpn.invalid"])
    }

    func testCertificateIdentityAndPermissionFailureCannotBeHiddenByFallback() async throws {
        for (host, expected) in [("lab.invalid", ReadFailure.certificateChanged), ("dashboard.invalid", .identity),
                                 ("denied.invalid", .denied)] {
            let saved = try await setup(host, badPin: host == "lab.invalid")
            do { _ = try await route(saved).read(); XCTFail() }
            catch let failure as ReadFailure { XCTAssertEqual(failure, expected) }
            try await store.removeProfile(saved)
        }
        let events = await lab.hosts
        XCTAssertEqual(events, ["lab.invalid", "dashboard.invalid", "denied.invalid"])
    }

    func testPathLossWhileProbingDoesNotStartSecondAddress() async throws {
        let saved = try await setup()
        let path = OSAllocatedUnfairLock(initialState: Optional<@Sendable () -> Void>.none)
        let chooser = AutomaticRoute(saved, store: store, probe: { [lab] endpoint, pin in
            path.withLock { $0 }?()
            return try await lab.probe(endpoint, pin)
        }, source: { _ in { signal in
            path.withLock { $0 = signal }
            signal()
            return {}
        } })
        do { _ = try await chooser.read(); XCTFail() } catch ProfileIssue.changed {}
        let events = await lab.hosts
        XCTAssertEqual(events, ["lab.invalid"])
    }

    func testProfileRemovalAndClosingRevokeSelection() async throws {
        let saved = try await setup()
        let chooser = route(saved)
        let result = try await chooser.read()
        await chooser.close()
        XCTAssertFalse(result.watch.valid)
        do { _ = try await chooser.read(); XCTFail() } catch ProfileIssue.changed {}
        try await store.removeProfile(saved)
        do { _ = try await route(saved).read(); XCTFail() } catch ProfileIssue.changed {}
        let events = await lab.hosts
        XCTAssertEqual(events, ["lab.invalid"])
    }
}
#endif
