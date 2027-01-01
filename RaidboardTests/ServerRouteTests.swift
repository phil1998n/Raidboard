// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerRouteTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())
    private let local = Data("synthetic".utf8)
    private let remote = Data("remote-test".utf8)

    private func primary(_ host: String = "lab.invalid") async throws -> SavedServer {
        let certificate = ServerCertificate(endpoint: try ServerEndpoint("https://" + host),
            fingerprint: String(repeating: "E9:A5:8B:32:", count: 7) + "AB:B7:67:11", expiry: .distantFuture, system: true)
        let entry = try SavedServer(name: "Work", certificate: certificate,
                                    identity: .init(id: "info:local", hostname: "Test Lab"))
        try await store.write(entry, key: local, replacing: nil)
        return entry
    }

    func testInvalidSecondAddressMetadataCannotSilentlyRevertToPrimary() async throws {
        let first = try await primary()
        let data = try JSONEncoder().encode(first)
        var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["alternate"])
        for (origin, fingerprint) in [("https://lab.invalid:443", first.fingerprint),
                                      ("https://vpn.invalid", "invalid"),
                                      ("http://vpn.invalid", first.fingerprint)] {
            object["alternate"] = ["origin": origin, "system": true, "fingerprint": fingerprint] as [String: Any]
            let record = try JSONSerialization.data(withJSONObject: object)
            XCTAssertThrowsError(try JSONDecoder().decode(SavedServer.self, from: record).target())
        }
        let legacy = try JSONDecoder().decode(SavedServer.self, from: data)
        XCTAssertEqual(legacy, first)
        let key = try await store.secret(for: legacy)
        XCTAssertEqual(key, local)
        try await store.removeProfile(first)
    }

    func testControlBytesInIdentityCannotCreateUnreadableProfile() async throws {
        let leaf = ServerCertificate(endpoint: try ServerEndpoint("https://lab.invalid"),
            fingerprint: Array(repeating: "A1", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let id = String(repeating: "\u{0}", count: 512)
        XCTAssertThrowsError(try SavedServer(name: "A", certificate: leaf, identity: .init(id: id, hostname: "Lab")))
    }
    private func vpnCertificate(_ address: String = "vpn.invalid") throws -> ServerCertificate {
        ServerCertificate(endpoint: try ServerEndpoint("https://" + address),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
    }

    private func alternate(_ first: SavedServer) async throws -> SavedServer {
        try await store.changeAlternate(first, .attach(try vpnCertificate(), remote))
    }

    func testDualKeychainEntryKeepsBothSecretsIsolatedThroughRotationAndRemoval() async throws {
        let first = try await primary()
        let both = try await alternate(first)
        XCTAssertEqual(first.id, both.id)
        XCTAssertNotEqual(first.revision, both.revision)
        XCTAssertEqual(try both.target().url.host, "lab.invalid")
        XCTAssertEqual(try both.target(alternate: true).url.host, "vpn.invalid")
        let records = try await store.profiles()
        XCTAssertEqual(records, [both])
        let data = try JSONEncoder().encode(records)
        XCTAssertNil(data.range(of: remote))
        XCTAssertNil(data.range(of: local))
        do { _ = try await store.secret(for: first); XCTFail() } catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        let rotated = try await store.changeAlternate(both, .replace(Data("new-remote".utf8)))
        let primaryKey = try await store.secret(for: rotated)
        XCTAssertEqual(primaryKey, local)
        let renewed = rotated.renewed()
        try await store.write(renewed, key: Data("new-local".utf8), replacing: rotated)
        let remoteKey = try await store.alternateSecret(for: renewed)
        XCTAssertEqual(remoteKey, Data("new-remote".utf8))
        do { _ = try await store.changeAlternate(both, .detach); XCTFail() } catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        let detached = try await store.changeAlternate(renewed, .detach)
        XCTAssertNil(detached.alternate)
        XCTAssertEqual(detached.id, first.id)
        do { _ = try await store.alternateSecret(for: detached); XCTFail() } catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        do { _ = try await store.alternateSecret(for: renewed); XCTFail() } catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        let preserved = try await store.secret(for: detached)
        XCTAssertEqual(preserved, Data("new-local".utf8))
        try await store.removeProfile(detached)
    }

    func testAliasesAndReflectedKeysCannotOverwriteExistingBinding() async throws {
        for (host, alias) in [("lab.invalid", "LAB.invalid:443"), ("[2001:db8::1]", "[2001:0db8:0:0:0:0:0:1]:443")] {
            let first = try await primary(host)
            for address in [alias, "remote-test.invalid", "synthetic.invalid"] {
                do { _ = try await store.changeAlternate(first, .attach(try vpnCertificate(address), remote)); XCTFail() }
                catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
            }
            let rows = try await store.profiles()
            XCTAssertEqual(rows, [first])
            try await store.removeProfile(first)
        }
    }

    func testAlternateRequiresNewKeyAndRevalidatesIdentityAndPermissionsBeforeCommit() async throws {
        let first = try await primary()
        for host in ["dashboard", "denied", "vpn"] {
            let access = ServerAccess(store: store)
            try access.prepareAlternate(first, target: ServerEndpoint("https://" + host + ".invalid"))
            await access.check(SimulatorServer.probe)?.value
            XCTAssertNil(access.read(.saved))
            XCTAssertNil(access.read(.attach))
            access.key = host == "vpn" ? "remote-test" : "synthetic"
            XCTAssertNil(access.read(.save("Other")))
            XCTAssertNil(access.read())
            XCTAssertNil(access.read(.replace))
            await access.read(.attach)?.value
            let rows = try await store.profiles()
            if host != "vpn" {
                XCTAssertEqual(access.failure, host == "denied" ? .denied : .identity)
                XCTAssertNil(access.value)
                XCTAssertEqual(rows, [first])
                continue
            }
            XCTAssertTrue(access.usingAlternate)
            XCTAssertEqual(access.selected?.id, first.id)
            XCTAssertEqual(access.selected?.alternate?.origin, "https://vpn.invalid")
            XCTAssertEqual(access.selected, rows.first)
            XCTAssertTrue(access.stored)
            XCTAssertEqual(access.value?.free, 1_000_000_000_000)
            let session = try XCTUnwrap(access.path)
            await access.refresh(session, probe: SimulatorServer.probe)?.value
            XCTAssertNotEqual(access.path, session)
            XCTAssertEqual(access.value?.free, 1_000_000_000_000)
            let saved = try XCTUnwrap(access.selected)
            try access.choose(saved)
            await access.check(SimulatorServer.probe)?.value
            await access.read(.saved)?.value
            XCTAssertFalse(access.usingAlternate)
            XCTAssertEqual(access.value?.free, 2_000_000_000_000)
            try await store.removeProfile(saved)
        }
    }

    func testWrongLeafAndRemovedAddressCannotUsePrimaryKeyOrReviveDetails() async throws {
        let first = try await primary()
        let both = try await alternate(first)
        let access = ServerAccess(store: store)
        try access.choose(both, alternate: true)
        await access.check { target, _ in
            let wrong = ServerCertificate(endpoint: target, fingerprint: both.fingerprint, expiry: .distantFuture, system: true)
            return .ready(VerifiedServer(certificate: wrong, transfer: { _ in XCTFail(); throw ReadFailure.invalid }))
        }?.value
        XCTAssertEqual(access.failure, .certificateChanged)
        XCTAssertNil(access.read(.saved))
        XCTAssertNil(access.value)
        try access.choose(both, alternate: true)
        await access.check(SimulatorServer.probe)?.value
        XCTAssertNotNil(access.verified)
        let detached = try await store.changeAlternate(both, .detach)
        await access.read(.saved)?.value
        XCTAssertEqual(access.issue, .changed)
        XCTAssertNil(access.verified)
        XCTAssertNil(access.value)
        XCTAssertThrowsError(try access.choose(detached, alternate: true))
        XCTAssertNil(access.endpoint)
        try await store.removeProfile(detached)
    }

    func testCancelledOrSupersededLinkCannotReplaceNewerProfile() async throws {
        let first = try await primary()
        let access = ServerAccess(store: store)
        let target = try ServerEndpoint("https://slow.invalid")
        try access.prepareAlternate(first, target: target)
        await access.check(SimulatorServer.probe)?.value
        access.key = "synthetic"
        let task = try XCTUnwrap(access.read(.attach))
        try await Task.sleep(for: .milliseconds(50))
        try access.choose(first)
        await task.value
        XCTAssertNil(access.value)
        XCTAssertEqual(access.endpoint, try first.target())
        let old = try await store.profiles()
        XCTAssertEqual(old, [first])
        try access.prepareAlternate(first, target: ServerEndpoint("https://vpn.invalid"))
        await access.check(SimulatorServer.probe)?.value
        let changed = first.renewed()
        try await store.write(changed, key: local, replacing: first)
        access.key = "remote-test"
        await access.read(.attach)?.value
        XCTAssertNil(access.value)
        XCTAssertEqual(access.issue, .changed)
        let current = try await store.profiles()
        XCTAssertEqual(current, [changed])
        try await store.removeProfile(changed)
    }

}
#endif
