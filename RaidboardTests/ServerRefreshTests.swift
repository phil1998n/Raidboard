// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerRefreshTests: XCTestCase {
    private func session(_ store: RefreshStore, guest: Bool = false) async throws -> ServerAccess {
        let session = ServerAccess(store: store)
        session.select(try ServerEndpoint("https://lab.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "synthetic"
        await session.read(guest ? .guest : .save("Office"))?.value
        XCTAssertEqual(session.value?.machines.first?.name, "Lab VM")
        XCTAssertNil(session.verified)
        return session
    }

    func testFreshProbeAndReducedGrantsReplaceSnapshotAndRejectOldButtons() async throws {
        let store = RefreshStore()
        let access = try await session(store)
        let old = try XCTUnwrap(access.path)
        let saved = try XCTUnwrap(access.selected)
        let task = try XCTUnwrap(access.refresh(old) { endpoint, expected in
            XCTAssertNil(expected)
            XCTAssertEqual(try saved.target(), endpoint)
            let count = await store.lookups
            XCTAssertEqual(count, 0)
            guard case .ready(let channel) = try await SimulatorServer.probe(endpoint, expected: nil) else {
                throw ReadFailure.tls
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                let response = try await channel.transfer(request)
                let text = String(decoding: response.data, as: UTF8.self)
                XCTAssertFalse(text.contains("Lab VM"))
                let body = text.replacingOccurrences(of: "VMS", with: "UNRELATED")
                return ServerReply(url: response.url, status: 200, mime: response.mime, data: Data(body.utf8))
            }))
        })
        XCTAssertNil(access.value)
        XCTAssertNotEqual(access.path, old)
        let current = try XCTUnwrap(access.path)
        XCTAssertNil(access.refresh(current, probe: SimulatorServer.probe))
        access.networkChanged(old)
        await task.value
        XCTAssertEqual(access.path, current)
        XCTAssertNil(access.refresh(old, probe: SimulatorServer.probe))
        XCTAssertEqual(access.selected, saved)
        XCTAssertFalse(access.stored)
        XCTAssertEqual(access.value?.canReadVMs, false)
        XCTAssertEqual(access.value?.machines, [])
        XCTAssertNil(access.attempt)
        XCTAssertNil(access.verified)
        XCTAssertTrue(access.key.isEmpty)
        let count = await store.lookups
        XCTAssertEqual(count, 1)
    }

    func testGuestAtSavedAddressCannotUseRefresh() async throws {
        let store = RefreshStore()
        let previous = try await session(store)
        let access = try await session(store, guest: true)
        for id in [previous.path, access.path] {
            XCTAssertNil(access.refresh(try XCTUnwrap(id)) { _, _ in XCTFail(); throw ReadFailure.denied })
        }
        let count = await store.lookups
        XCTAssertEqual(count, 0)
        XCTAssertNotNil(access.value)
        XCTAssertNil(access.selected)
    }

    func testInvalidFreshTrustStopsBeforeKeyLookup() async throws {
        for fault in ["expiry", "certificate", "address", "policy"] {
            let store = RefreshStore()
            let access = try await session(store)
            let saved = try XCTUnwrap(access.selected)
            let task = try XCTUnwrap(access.refresh(try XCTUnwrap(access.path)) { target, _ in
                let leaf = ServerCertificate(
                    endpoint: fault == "address" ? try ServerEndpoint("https://other.invalid") : target,
                    fingerprint: fault == "certificate" ? "changed" : saved.fingerprint,
                    expiry: fault == "expiry" ? .distantPast : .distantFuture, system: fault != "policy")
                return .ready(VerifiedServer(certificate: leaf, transfer: { _ in XCTFail(); throw ReadFailure.invalid }))
            })
            await task.value
            XCTAssertEqual(access.failure, fault == "expiry" ? .tls : .certificateChanged)
            XCTAssertNil(access.value)
            XCTAssertNil(access.path)
            XCTAssertNil(access.verified)
            let count = await store.lookups
            XCTAssertEqual(count, 0)
        }
    }

    func testSavedCustomTrustChecksTheSameLeafTwiceBeforeUsingTheKey() async throws {
        let store = RefreshStore()
        let access = ServerAccess(store: store)
        let target = try ServerEndpoint("https://lab.invalid")
        access.select(target)
        let leaf = ServerCertificate(endpoint: target, fingerprint: Array(repeating: "AA", count: 32).joined(separator: ":"),
                                     expiry: .distantFuture, system: false)
        let probe: ServerAccess.Probe = { _, expected in
            guard expected == leaf else { return .review(leaf) }
            return .ready(VerifiedServer(certificate: leaf, transfer: SimulatorServer.reply))
        }
        await access.check(probe)?.value
        let first = try XCTUnwrap(access.review)
        access.compared = true
        await access.approve(first, probe: probe)?.value
        access.key = "synthetic"
        await access.read(.save("Local"))?.value
        let task = try XCTUnwrap(access.refresh(try XCTUnwrap(access.path), probe: probe))
        await task.value
        XCTAssertNil(access.review)
        XCTAssertFalse(access.compared)
        XCTAssertNil(access.approve(first, probe: probe))
        XCTAssertNotNil(access.value)
        let after = await store.lookups
        XCTAssertEqual(after, 1)
    }

    func testLockedRemovedOrReplacedProfileCannotReuseSnapshot() async throws {
        for fault in [RefreshStore.State.locked, .removed, .renewed] {
            let store = RefreshStore()
            let access = try await session(store)
            await store.set(fault)
            let task = try XCTUnwrap(access.refresh(try XCTUnwrap(access.path), probe: SimulatorServer.probe))
            await task.value
            XCTAssertEqual(access.issue, fault == .locked ? .locked : .changed)
            XCTAssertNil(access.value)
            XCTAssertNil(access.verified)
            XCTAssertNil(access.path)
            XCTAssertNil(access.read(.saved))
        }
    }

    func testLateProbeCannotReadKeyAfterCancellationSwitchOrNetworkLoss() async throws {
        for action in ["cancel", "same", "path", "reset"] {
            let store = RefreshStore()
            let access = try await session(store)
            let saved = try XCTUnwrap(access.selected)
            let task = try XCTUnwrap(access.refresh(try XCTUnwrap(access.path)) { target, _ in
                await store.pause()
                return try await SimulatorServer.probe(target, expected: nil)
            })
            await store.waitUntilPaused()
            let token = try XCTUnwrap(access.attempt)
            switch action {
            case "cancel": access.cancel(token)
            case "same": try access.choose(saved)
            case "path": access.networkChanged(try XCTUnwrap(access.path))
            default: access.reset()
            }
            await store.release()
            await task.value
            XCTAssertNil(access.value)
            XCTAssertNil(access.path)
            XCTAssertNil(access.attempt)
            XCTAssertNil(access.verified)
            XCTAssertEqual(access.failure, action == "path" ? .connectionLost : nil)
            let count = await store.lookups
            XCTAssertEqual(count, 0)
        }
    }

    func testCancelledTaskWhileFetchingKeyCannotLeaveAnAuthorizedChannel() async throws {
        let store = RefreshStore()
        let access = try await session(store)
        await store.set(.pauseLookup)
        let task = try XCTUnwrap(access.refresh(try XCTUnwrap(access.path)) { target, _ in
            guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: nil) else {
                throw ReadFailure.tls
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: { _ in
                XCTFail("No authenticated query after cancellation")
                throw ReadFailure.denied
            }))
        })
        await store.waitUntilPaused()
        task.cancel()
        await store.release()
        await task.value
        XCTAssertNil(access.value)
        XCTAssertNil(access.attempt)
        XCTAssertNil(access.path)
        XCTAssertNil(access.verified)
        XCTAssertNil(access.failure)
    }

    func testRevocationDuringFinalRequestOrSwitchBeforeReplyCannotPublish() async throws {
        for switching in [true, false] {
            let store = RefreshStore()
            let access = try await session(store)
            let task = try XCTUnwrap(access.refresh(try XCTUnwrap(access.path)) { endpoint, _ in
                guard case .ready(let channel) = try await SimulatorServer.probe(endpoint, expected: nil) else {
                    throw ReadFailure.tls
                }
                return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                    let reply = try await channel.transfer(request)
                    if String(decoding: reply.data, as: UTF8.self).contains("Lab VM") { await store.pause() }
                    return reply
                }))
            })
            await store.waitUntilPaused()
            XCTAssertNil(access.value)
            if switching {
                access.select(try ServerEndpoint("https://dashboard.invalid"))
                await access.check(SimulatorServer.probe)?.value
                access.key = "synthetic"
                await access.read()?.value
            } else {
                await store.set(.renewed)
            }
            await store.release()
            await task.value
            XCTAssertEqual(access.value?.name, switching ? "Lab North" : nil)
            XCTAssertEqual(access.issue, switching ? nil : .changed)
            XCTAssertNil(access.verified)
        }
    }

    func testIdentityOrPermissionLossCannotLeaveOldReadOrTrust() async throws {
        for reason in [ReadFailure.identity, .denied] {
            let store = RefreshStore()
            let access = try await session(store)
            let task = try XCTUnwrap(access.refresh(try XCTUnwrap(access.path)) { endpoint, _ in
                guard case .ready(let channel) = try await SimulatorServer.probe(endpoint, expected: nil) else {
                    throw ReadFailure.tls
                }
                return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
                    let reply = try await channel.transfer(request)
                    let text = String(decoding: reply.data, as: UTF8.self)
                    if reason == .denied && text.contains("VIEWER") { throw ReadFailure.denied }
                    let body = reason == .identity ? text.replacingOccurrences(of: "info:local", with: "changed") : text
                    return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
                }))
            })
            await task.value
            XCTAssertEqual(access.failure, reason)
            XCTAssertNil(access.value)
            XCTAssertNil(access.verified)
            XCTAssertNil(access.path)
        }
    }
}

private actor RefreshStore: ProfileStorage {
    enum State { case ready, locked, removed, renewed, pauseLookup }
    private var state = State.ready
    private var profile: SavedServer?
    private(set) var lookups = 0
    private var continuation: CheckedContinuation<Void, Never>?

    func set(_ state: State) { self.state = state }
    func profiles() throws -> [SavedServer] {
        guard state != .locked else { throw VaultError.locked }
        guard let profile, state != .removed else { return [] }
        return [state == .renewed ? profile.renewed() : profile]
    }
    func secret(for server: SavedServer) async throws -> Data {
        lookups += 1
        if state == .pauseLookup { await pause() }
        guard try profiles().contains(server) else { throw ProfileIssue.changed }
        return Data("synthetic".utf8)
    }
    func write(_ server: SavedServer, key: Data, replacing: SavedServer?) throws {
        XCTAssertNil(profile)
        XCTAssertEqual(key, Data("synthetic".utf8))
        profile = server
    }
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
    func rename(_ server: SavedServer, to name: String) throws -> SavedServer { XCTFail(); throw ProfileIssue.changed }
    func removeProfile(_ server: SavedServer) throws { XCTFail() }
    func pause() async { await withCheckedContinuation { continuation = $0 } }
    func release() { continuation?.resume(); continuation = nil }
    func waitUntilPaused() async {
        for _ in 0..<1000 {
            if continuation != nil { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("Did not reach delayed operation")
    }
}
#endif
