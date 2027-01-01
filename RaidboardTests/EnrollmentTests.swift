// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class EnrollmentTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())

    private func enroll(_ url: String, key: String = "synthetic") async throws -> ServerAccess {
        let session = ServerAccess(store: store, automaticEnrollment: true)
        session.select(try ServerEndpoint(url))
        await session.check(SimulatorServer.probe)?.value
        session.key = key
        await session.submit()?.value
        return session
    }

    private func clean() async throws {
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    func testNewProfileBetweenProbeAndReadCannotCreateDuplicateOrReceiveAKey() async throws {
        let waiting = ServerAccess(store: store, automaticEnrollment: true)
        let endpoint = try ServerEndpoint("https://lab.invalid")
        waiting.select(endpoint)
        await waiting.check { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                XCTFail("Superseded enrollment sent a credential")
                return try await channel.transfer(request)
            }))
        }?.value
        let actual = try await enroll("https://lab.invalid")
        let current = try XCTUnwrap(actual.selected)
        waiting.key = "synthetic"
        await waiting.submit()?.value
        XCTAssertEqual(waiting.issue, .changed)
        XCTAssertNil(waiting.value)
        let rows = try await store.profiles()
        XCTAssertEqual(rows, [current])
        try await clean()
    }

    func testRevisedProfileBetweenProbeAndReplacementStopsBeforeAnAuthenticatedRead() async throws {
        let actual = try await enroll("https://lab.invalid")
        let current = try XCTUnwrap(actual.selected)
        let waiting = ServerAccess(store: store, automaticEnrollment: true)
        waiting.select(try current.target())
        await waiting.check { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                XCTFail("Stale replacement sent a credential")
                return try await channel.transfer(request)
            }))
        }?.value
        let revised = try await store.rename(current, to: "Another")
        waiting.key = "synthetic"
        await waiting.submit()?.value
        XCTAssertEqual(waiting.issue, .changed)
        XCTAssertNil(waiting.value)
        let rows = try await store.profiles()
        XCTAssertEqual(rows, [revised])
        try await clean()
    }

    func testReenrollmentPreservesCustomNameIdentityAndSecondSecretAcrossEquivalentOrigins() async throws {
        let first = try await enroll("https://lab.invalid")
        let current = try XCTUnwrap(first.selected)
        XCTAssertEqual(current.name, "Test Lab")
        let renamed = try await store.rename(current, to: "Basement")
        let other = try ServerEndpoint("https://vpn.invalid")
        guard case .ready(let channel) = try await SimulatorServer.probe(other, expected: nil) else {
            return XCTFail()
        }
        let dual = try await store.changeAlternate(renamed, .attach(channel.certificate, Data("remote-test".utf8)))
        let repeatLogin = try await enroll("https://LAB.invalid:443")
        let updated = try XCTUnwrap(repeatLogin.selected)
        XCTAssertEqual(updated.name, "Basement")
        XCTAssertEqual(updated.id, dual.id)
        XCTAssertNotEqual(updated.revision, dual.revision)
        XCTAssertEqual(updated.alternate, dual.alternate)
        let secondKey = try await store.alternateSecret(for: updated)
        XCTAssertEqual(secondKey, Data("remote-test".utf8))
        let rows = try await store.profiles()
        XCTAssertEqual(rows, [updated])
        try await clean()
    }

    func testChangedCertificateOnDuplicateAddressCannotEnableOrSendExistingSecret() async throws {
        let first = try await enroll("https://lab.invalid")
        let saved = try XCTUnwrap(first.selected)
        let duplicate = ServerAccess(store: store, automaticEnrollment: true)
        duplicate.select(try saved.target())
        await duplicate.check { endpoint, _ in
            let changed = ServerCertificate(endpoint: endpoint, fingerprint: String(repeating: "CD:", count: 31) + "CD",
                                            expiry: .distantFuture, system: true)
            return .ready(VerifiedServer(certificate: changed, transfer: { _ in
                XCTFail("No key before new review")
                throw ReadFailure.invalid
            }))
        }?.value
        XCTAssertEqual(duplicate.review?.previous, saved.fingerprint)
        XCTAssertNil(duplicate.beginLogin())
        XCTAssertNil(duplicate.read(.saved))
        XCTAssertNil(duplicate.submit())
        let rows = try await store.profiles()
        XCTAssertEqual(rows, [saved])
        try await clean()
    }

    func testDifferentOriginsWithSameHostnameAreSeparateAndCancelCannotRestoreOldGrant() async throws {
        let a = try await enroll("https://lab.invalid")
        let b = try await enroll("https://lab.invalid:444")
        XCTAssertEqual(a.selected?.name, "Test Lab")
        XCTAssertEqual(b.selected?.name, "Test Lab (2)")
        let rows = try await store.profiles()
        XCTAssertEqual(rows.count, 2)
        a.select(try ServerEndpoint("https://lab.invalid"))
        await a.check(SimulatorServer.probe)?.value
        let request = try XCTUnwrap(a.beginLogin())
        a.reset()
        a.endLogin(request, callback: URL(string: request.redirect + "?state=\(request.state)&api_key=synthetic"))
        let after = try await store.profiles()
        XCTAssertEqual(after, rows)
        XCTAssertNil(a.selected)
        XCTAssertTrue(a.key.isEmpty)
        try await clean()
    }
}
#endif
