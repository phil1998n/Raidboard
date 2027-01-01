// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class SavedServerTests: XCTestCase {
    private let namespace = UUID()
    private let secret = Data("synthetic".utf8)

    private func verified(_ store: any ProfileStorage, host: String = "lab") async throws -> ServerAccess {
        let access = ServerAccess(store: store)
        access.select(try ServerEndpoint("https://" + host + ".invalid"))
        await access.check(SimulatorServer.probe)?.value
        XCTAssertNotNil(access.verified)
        return access
    }

    private func save(_ store: any ProfileStorage, name: String = "Office") async throws -> SavedServer {
        let session = try await verified(store)
        session.key = "synthetic"
        await session.read(.save(name))?.value
        XCTAssertNotNil(session.value)
        XCTAssertTrue(session.key.isEmpty)
        return try XCTUnwrap(session.selected)
    }

    func testRealKeychainReloadReplacementDeletionAndSameAddressRecreation() async throws {
        let store = DeviceKeychain(profileNamespace: namespace)
        let first = try await save(store)
        let second = try await save(store, name: "Home")
        let reopened = DeviceKeychain(profileNamespace: namespace)
        let saved = try await reopened.profiles()
        XCTAssertEqual(Set(saved.map(\.id)), [first.id, second.id])
        let metadata = try JSONEncoder().encode(saved)
        XCTAssertFalse(String(decoding: metadata, as: UTF8.self).contains("synthetic"))
        let read = try await reopened.secret(for: first)
        XCTAssertEqual(read, secret)
        let replacement = first.renewed()
        try await reopened.write(replacement, key: Data("different".utf8), replacing: first)
        let current = try await store.secret(for: replacement)
        XCTAssertEqual(current, Data("different".utf8))
        do { _ = try await store.secret(for: first); XCTFail() } catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        do { try await store.removeProfile(first); XCTFail() } catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        try await store.removeProfile(replacement)
        let again = try await save(store)
        XCTAssertNotEqual(first.id, again.id)
        do { _ = try await store.secret(for: replacement); XCTFail() } catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        let other = try await store.secret(for: second)
        XCTAssertEqual(other, secret)
        try await store.removeProfile(second)
        try await store.removeProfile(again)
        let empty = try await reopened.profiles()
        XCTAssertTrue(empty.isEmpty)
    }

    func testGuestDoesNotReadKeychainAndRejectedLoginCannotReplaceKey() async throws {
        let store = DeviceKeychain(profileNamespace: namespace)
        let profile = try await save(store)
        let session = ServerAccess(store: store)
        try session.choose(profile)
        XCTAssertNil(session.read(.saved))
        await session.check(SimulatorServer.probe)?.value
        session.key = "foreign"
        XCTAssertNil(session.read())
        XCTAssertNil(session.read(.replace))
        session.startReplacement()
        session.key = "wrong"
        await session.read(.replace)?.value
        XCTAssertNil(session.value)
        let preserved = try await store.secret(for: profile)
        XCTAssertEqual(preserved, secret)
        session.select(try ServerEndpoint(profile.origin))
        await session.check(SimulatorServer.probe)?.value
        XCTAssertNil(session.selected)
        XCTAssertNil(session.read(.saved))
        XCTAssertNil(session.read())
        session.key = "synthetic"
        await session.read()?.value
        XCTAssertNotNil(session.value)
        XCTAssertNil(session.selected)
        try await store.removeProfile(profile)
    }

    func testValidKeyRotationKeepsIDAndRevokesTheOldRevision() async throws {
        let store = DeviceKeychain(profileNamespace: namespace)
        let first = try await save(store)
        let session = ServerAccess(store: store)
        try session.choose(first)
        await session.check(SimulatorServer.probe)?.value
        session.startReplacement()
        session.key = "synthetic"
        await session.read(.replace)?.value
        let latest = try XCTUnwrap(session.selected)
        XCTAssertTrue(latest.replaces(first))
        XCTAssertEqual(latest.id, first.id)
        XCTAssertTrue(session.stored)
        XCTAssertNotNil(session.value)
        let stale = ServerAccess(store: store)
        try stale.choose(first)
        await stale.check(SimulatorServer.probe)?.value
        await stale.read(.saved)?.value
        XCTAssertEqual(stale.issue, .changed)
        XCTAssertNil(stale.value)
        try await store.removeProfile(latest)
    }

    func testForeignAuthenticatedIdentityStopsBeforeAnyAdditionalQuery() async throws {
        let store = DeviceKeychain(profileNamespace: namespace)
        let server = try await save(store)
        let session = ServerAccess(store: store)
        try session.choose(server)
        await session.check { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.tls
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                let reply = try await channel.transfer(request)
                XCTAssertTrue(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("Identity"))
                let body = String(decoding: reply.data, as: UTF8.self).replacingOccurrences(of: "info:local", with: "info:other")
                return ServerReply(url: reply.url, status: reply.status, mime: reply.mime, data: Data(body.utf8))
            }))
        }?.value
        await session.read(.saved)?.value
        XCTAssertEqual(session.failure, .identity)
        XCTAssertNil(session.value)
        XCTAssertNil(session.verified)
        try await store.removeProfile(server)
    }

    func testServerEchoOfSecretCannotEnterListMetadata() async throws {
        let store = DeviceKeychain(profileNamespace: namespace)
        let session = try await verified(store)
        let cert = try XCTUnwrap(session.verified?.certificate)
        for identity in [ServerReader.ServerIdentity(id: "info:synthetic", hostname: "Tower"),
                         ServerReader.ServerIdentity(id: "id:one", hostname: "synthetic")] {
            let item = try SavedServer(name: "Profile", certificate: cert, identity: identity)
            do { try await store.write(item, key: secret, replacing: nil); XCTFail("Secret in public attributes") }
            catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        }
        let records = try await store.profiles()
        for item in records { try await store.removeProfile(item) }
        XCTAssertTrue(records.isEmpty)
    }

    func testInvisibleProfileNamesCannotBeCreatedButOldRecordsRemainAccessible() throws {
        let hidden = ["\u{FE0F}", "\u{3164}", " \u{034F} "]
        for name in hidden {
            XCTAssertThrowsError(try SavedServer.checkedName(name)) {
                XCTAssertEqual($0 as? ProfileIssue, .name)
            }
        }
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://lab.invalid"),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let profile = try SavedServer(name: "Winter", certificate: cert, identity: .init(id: "info:local", hostname: "Test Lab"))
        let data = try JSONEncoder().encode(profile)
        var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["name"] = hidden[0]
        let legacy = try JSONDecoder().decode(SavedServer.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(try legacy.target(), cert.endpoint)
        XCTAssertEqual(try SavedServer.checkedName(" ☀️ "), "☀️")
    }

    func testNamesDenialAndCancellationBeforeCommit() async throws {
        let store = DeviceKeychain(profileNamespace: namespace)
        let first = try await save(store)
        for name in ["  ", "oFFice ", "abc\u{202E}", String(repeating: "a", count: 51), "synthetic"] {
            let session = try await verified(store)
            session.key = "synthetic"
            await session.read(.save(name))?.value
            XCTAssertNil(session.value)
            XCTAssertNotNil(session.issue)
        }
        let denied = try await verified(store, host: "denied")
        denied.key = "synthetic"
        await denied.read(.save("denied"))?.value
        XCTAssertNil(denied.value)
        let slow = try await verified(store, host: "slow")
        slow.key = "synthetic"
        let task = try XCTUnwrap(slow.read(.save("stale")))
        try await Task.sleep(for: .milliseconds(50))
        try slow.choose(first)
        await task.value
        XCTAssertNil(slow.value)
        let saved = try await store.profiles()
        XCTAssertEqual(saved, [first])
        try await store.removeProfile(first)
    }

    func testCertificateChangeRejectsSavedRequestBeforeVaultLookup() async throws {
        let store = DeviceKeychain(profileNamespace: namespace)
        let first = try await save(store)
        let locked = LockedProfiles()
        let access = ServerAccess(store: locked)
        try access.choose(first)
        await access.check { target, _ in
            .ready(VerifiedServer(certificate: .init(endpoint: target, fingerprint: "changed", expiry: .distantFuture,
                                                      system: true), transfer: { _ in XCTFail(); throw ReadFailure.denied }))
        }?.value
        XCTAssertEqual(access.failure, .certificateChanged)
        XCTAssertNil(access.read(.saved))
        let count = await locked.lookups
        XCTAssertEqual(count, 0)
        try await store.removeProfile(first)
    }

    func testLockedStoreDropsBothLoadAndSaveWithoutPublishingData() async throws {
        let store = DeviceKeychain(profileNamespace: namespace)
        let first = try await save(store)
        let locked = LockedProfiles()
        let session = try await verified(locked)
        session.key = "synthetic"
        await session.read(.save("Home"))?.value
        XCTAssertEqual(session.issue, .locked)
        XCTAssertNil(session.value)
        XCTAssertTrue(session.key.isEmpty)
        try session.choose(first)
        await session.check(SimulatorServer.probe)?.value
        await session.read(.saved)?.value
        XCTAssertEqual(session.issue, .locked)
        XCTAssertNil(session.value)
        let calls = await locked.lookups
        XCTAssertEqual(calls, 1)
        try await store.removeProfile(first)
    }

    func testLateKeyLookupCannotSendAfterSwitchToGuest() async throws {
        let store = DeviceKeychain(profileNamespace: namespace)
        let first = try await save(store)
        let locked = LockedProfiles(delay: true)
        let session = ServerAccess(store: locked)
        try session.choose(first)
        await session.check { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.tls
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { _ in
                XCTFail("Stale credential forwarded")
                throw ReadFailure.denied
            }))
        }?.value
        let request = try XCTUnwrap(session.read(.saved))
        await locked.waitForLookup()
        session.select(try ServerEndpoint(first.origin))
        await locked.release()
        await request.value
        XCTAssertNil(session.value)
        XCTAssertNil(session.issue)
        XCTAssertNil(session.selected)
        try await store.removeProfile(first)
    }
}

actor LockedProfiles: ProfileStorage {
    private(set) var lookups = 0
    private let delay: Bool
    private var gate: CheckedContinuation<Void, Never>?
    init(delay: Bool = false) { self.delay = delay }
    func profiles() throws -> [SavedServer] { throw VaultError.locked }
    func rename(_ server: SavedServer, to name: String) async throws -> SavedServer {
        guard delay else { throw VaultError.locked }
        // Model a completed Keychain operation that reports success after dismissal.
        await withCheckedContinuation { gate = $0 }
        return try server.renamed(name)
    }
    func secret(for server: SavedServer) async throws -> Data {
        lookups += 1
        if delay {
            await withCheckedContinuation { gate = $0 }
            return Data("synthetic".utf8)
        }
        throw VaultError.locked
    }
    func waitForLookup() async {
        for _ in 0..<1000 {
            if gate != nil { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("No lookup")
    }
    func release() { gate?.resume() }
    func write(_ server: SavedServer, key: Data, replacing: SavedServer?) throws { throw VaultError.locked }
    func changeCertificate(_ server: SavedServer, alternate: Bool, certificate: ServerCertificate,
                           key: Data) throws -> SavedServer {
        XCTFail()
        throw ProfileIssue.changed
    }
    func alternateSecret(for server: SavedServer) throws -> Data { XCTFail(); throw ProfileIssue.changed }
    func changeAlternate(_ server: SavedServer, _ change: AlternateChange) throws -> SavedServer {
        XCTFail()
        throw ProfileIssue.changed
    }
    func removeProfile(_ server: SavedServer) throws { throw VaultError.locked }
}
#endif
