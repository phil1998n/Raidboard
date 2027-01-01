// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

@MainActor
final class HomeTests: XCTestCase {
    func testOneCardPerServiceKeepsVerifiedIPv6FallbackAndPrefersIPv4() async throws {
        let discovery = LocalDiscovery { target in
            if target.ip == "192.168.10.240" { throw ReadFailure.invalid }
        }
        let service = BonjourRequest.Service(name: "NAS", index: 17)
        let id = discovery.begin()
        func emit(_ ip: String, _ add: Bool = true) {
            discovery.candidate(service, ip: ip, port: 5443, txt: ["v": Data("1".utf8), "https": Data("1".utf8)],
                                add: add, session: id)
        }
        emit("fd00::7")
        emit("192.168.10.240")
        emit("192.168.10.12")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(discovery.list.results.map(\.address), ["https://192.168.10.12:5443"])
        emit("192.168.10.12", false)
        XCTAssertEqual(discovery.list.results.map(\.address), ["https://[fd00::7]:5443"])
        emit("fd00::7", false)
        XCTAssertTrue(discovery.list.results.isEmpty)
        discovery.close()
    }

    func testMultiAddressTimeoutWrongServiceWithdrawalAndRetry() async throws {
        let discovery = LocalDiscovery { target in
            XCTAssertEqual(target.port, 5443)
            XCTAssertTrue(target.pinned)
            switch target.ip {
            case "192.168.10.12": return
            case "192.168.10.241": throw ReadFailure.invalid
            case "fd00::7": throw ReadFailure.unavailable
            case "192.168.10.240": try? await Task.sleep(for: .milliseconds(130))
            default: XCTFail("Unexpected peer"); throw ReadFailure.identity
            }
        }
        let service = BonjourRequest.Service(name: "NAS", index: 17)
        let id = discovery.begin()
        func emit(_ ip: String, _ add: Bool = true) {
            discovery.candidate(service, ip: ip, port: 5443, txt: ["v": Data("1".utf8), "https": Data("1".utf8)],
                                add: add, session: id)
        }
        for ip in ["192.168.10.240", "192.168.10.241", "fd00::7", "203.0.113.1", "192.168.10.12"] { emit(ip) }
        emit("192.168.10.240", false)
        try await Task.sleep(for: .milliseconds(170))
        XCTAssertEqual(discovery.checked, 4)
        XCTAssertEqual(discovery.list.results.map(\.address), ["https://192.168.10.12:5443"])
        discovery.remove(service, id)
        XCTAssertTrue(discovery.list.results.isEmpty)
        emit("192.168.10.240")
        await Task.yield()
        discovery.fail(-65570)
        XCTAssertTrue(discovery.denied)
        _ = discovery.begin()
        emit("192.168.10.12")
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertTrue(discovery.list.results.isEmpty)
        XCTAssertFalse(discovery.denied)
        discovery.close()
    }

    func testNoProtocolReinterpretationAndStableSelection() async throws {
        XCTAssertThrowsError(try HomeInput("http://example.invalid:8000"))
        XCTAssertThrowsError(try HomeInput("http://user@example.local:8000"))
        XCTAssertThrowsError(try HomeInput("10.0.0.1:8000/graphql"))
        XCTAssertThrowsError(try HomeInput("10.0.0.1?target=bad"))
        XCTAssertEqual(try HomeInput("https://10.0.0.1:80").direct,
                       .local(try LANAddress(pinned: "https://10.0.0.1:80")))
        XCTAssertEqual(try HomeInput("HTTP://100.64.10.5:5443").direct,
                       .local(try LANAddress("http://100.64.10.5:5443")))
        XCTAssertEqual(try HomeInput("example.invalid:5443").direct,
                       .standard(try ServerEndpoint("https://example.invalid:5443")))
        let peers = try ["10.0.0.2", "10.0.0.3", "[fd00::1]", "10.0.0.8", "10.0.0.5"].map {
            try LANAddress(pinned: "https://" + $0 + ":5443")
        }
        let result = try await HomeInput.pick(peers) { peer in
            switch peer.ip {
            case "10.0.0.2": throw ReadFailure.invalid
            case "10.0.0.3": try await Task.sleep(for: .milliseconds(80))
            case "fd00::1": throw ReadFailure.unavailable
            case "10.0.0.8": return
            default: XCTFail("No more contacts once a candidate succeeds")
            }
        }
        XCTAssertEqual(result, peers[1])
    }

    func testSavedLocalPinIsRecheckedBeforeUseAndChangeRequiresFreshConsent() async throws {
        let endpoint = try ServerEndpoint("https://192.168.10.12:5443")
        let cert = ServerCertificate(endpoint: endpoint, fingerprint: Array(repeating: "AA", count: 32).joined(separator: ":"),
                                     expiry: .distantFuture, system: false)
        let profile = try SavedServer(name: "Test", certificate: cert, identity: .init(id: "test", hostname: "Tower"))
        let vault = DeviceKeychain(profileNamespace: UUID())
        try await vault.write(profile, key: Data("synthetic".utf8), replacing: nil)
        let access = ServerAccess(store: vault)
        try access.choose(profile)
        await access.check { _, expected in
            guard let expected else { return .review(cert) }
            XCTAssertEqual(expected, cert)
            return .ready(VerifiedServer(certificate: cert, transfer: { _ in
                XCTFail("Key sent before user read"); throw ReadFailure.denied
            }))
        }?.value
        XCTAssertEqual(access.verified?.certificate, cert)
        XCTAssertNil(access.review)
        try access.choose(profile)
        let changed = ServerCertificate(endpoint: endpoint, fingerprint: String(cert.fingerprint.replacingOccurrences(of: "A", with: "B")),
                                        expiry: .distantFuture, system: false)
        await access.check { _, _ in .review(changed) }?.value
        XCTAssertEqual(access.review?.previous, cert.fingerprint)
        XCTAssertNil(access.read(.saved))
        access.compared = true
        await access.approve(try XCTUnwrap(access.review)) { _, _ in .review(cert) }?.value
        XCTAssertNil(access.verified)
        XCTAssertNil(access.read(.saved))
        try await vault.removeProfile(profile)
    }
}
