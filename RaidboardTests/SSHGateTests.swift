// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
import os
@testable import Raidboard

private actor HandshakeLab: SSHHandshake {
    let offered: SSHKey
    var events = [String]()
    init(_ byte: UInt8) throws {
        offered = try SSHKey(Data([0,0,0,11]) + Data("ssh-ed25519".utf8) + Data([0,0,0,32]) + Data(repeating: byte, count: 32))
    }
    func negotiate(_ host: SSHHost, pinned: SSHKey?) throws -> SSHKey {
        events.append("handshake")
        return offered
    }
    func authenticate(_ login: SSHLogin) throws { throw SSHFailure.rejected }
    func authenticate(_ password: Data) throws {
        events.append("login")
        if password != Data("fixture".utf8) { throw SSHFailure.rejected }
    }
    func open(_ destination: SSHDestination) throws { events.append("open") }
    func disconnect() { events.append("close") }
}

@MainActor
final class SSHGateTests: XCTestCase {
    let vault = DeviceKeychain(profileNamespace: UUID())
    let live = OSAllocatedUnfairLock(initialState: true)
    private func gate(_ destination: SSHDestination = .server) async throws -> SSHGate {
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://shell.invalid"),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let saved = try SavedServer(name: "Files", certificate: cert, identity: .init(id: "info:local", hostname: "Test Lab"))
        try await vault.write(saved, key: Data("mock".utf8), replacing: nil)
        return SSHGate(keychain: vault, target: try ReadingTarget(saved), port: 22, destination: destination,
                       current: { [live] in live.withLock { $0 } })
    }

    override func tearDown() async throws {
        for row in try await vault.profiles() {
            try await vault.removeSSHPin(row.id)
            try await vault.removeProfile(row)
        }
    }

    func testLinkedRuntime() {
        XCTAssertEqual(SSHSession.version, "1.11.1")
        for file in ["libssh2-LICENSE", "OpenSSL-LICENSE"] {
            XCTAssertNotNil(Bundle.main.url(forResource: file, withExtension: "txt"))
        }
    }

    func testInvalidDockerTargetsAndPortsNeverReachSSH() async throws {
        let valid = String(repeating: "a", count: 64)
        for bad in ["", "-all", "x\n", "a;id", "n/o", "n s", "x$(test)", "n\u{0}"] {
            XCTAssertThrowsError(try SSHDestination.shell(id: valid, name: bad).command())
        }
        XCTAssertThrowsError(try SSHDestination.logs(id: "a b", name: "test").command())
        XCTAssertTrue(try XCTUnwrap(SSHDestination.shell(id: valid, name: "notes").command()).contains(valid))
        XCTAssertTrue(try XCTUnwrap(SSHDestination.logs(id: valid, name: "notes").command()).hasSuffix(valid))
        let entry = try await gate()
        for port in [-1,0,65536] { XCTAssertThrowsError(try SSHHost(entry.target, port: port)) }
        XCTAssertThrowsError(try SSHKey(Data([255,255,255,255] + [UInt8](repeating: 1,count: 18))))
    }

    func testUnknownAndChangedHostNeverAskForPassword() async throws {
        let entry = try await gate()
        let first = try HandshakeLab(7)
        do {
            try await entry.start(first, approve: { true }, review: { _,_ in false }, password: { XCTFail(); return Data() })
            XCTFail()
        } catch SSHFailure.untrusted(let hash) { XCTAssertTrue(hash.hasPrefix("SHA256:")) }
        let unknown = await first.events
        XCTAssertEqual(unknown, ["handshake", "close"])
        let good = try HandshakeLab(7)
        try await entry.start(good, approve: { true }, review: { host, key in
            host.name == "shell.invalid" && key.algorithm == "ssh-ed25519"
        }, password: { Data("fixture".utf8) })
        let success = await good.events
        XCTAssertEqual(success, ["handshake","login","open"])
        let other = try HandshakeLab(8)
        do {
            try await entry.start(other, approve: { true }, review: { _,_ in XCTFail(); return true },
                                  password: { XCTFail(); return Data() })
            XCTFail()
        } catch SSHFailure.hostChanged(let hash) { XCTAssertNotEqual(hash, good.offered.fingerprint) }
        let mismatch = await other.events
        XCTAssertEqual(mismatch, ["handshake","close"])
    }

    func testRevocationWhilePasswordSheetIsOpenPreventsAuthentication() async throws {
        let entry = try await gate(.files)
        let wire = try HandshakeLab(4)
        do {
            try await entry.start(wire, approve: { true }, review: { _,_ in true }, password: { [live] in
                live.withLock { $0 = false }
                return Data("fixture".utf8)
            })
            XCTFail()
        } catch SSHFailure.blocked {}
        let events = await wire.events
        XCTAssertEqual(events, ["handshake","close"])
    }

    func testRevokingPinDuringEntryStopsLogin() async throws {
        let entry = try await gate()
        let wire = try HandshakeLab(2)
        do {
            try await entry.start(wire, approve: { true }, review: { _,_ in true }, password: {
                try await entry.keychain.removeSSHPin(entry.target.server.id)
                return Data("fixture".utf8)
            })
            XCTFail()
        } catch SSHFailure.changed {}
        let events = await wire.events
        XCTAssertEqual(events, ["handshake","close"])
    }

    func testCancelledDeviceAndBadPasswordAreNotRetried() async throws {
        let entry = try await gate()
        let wire = try HandshakeLab(1)
        do {
            try await entry.start(wire, approve: { false }, review: { _,_ in XCTFail(); return true },
                                  password: { XCTFail(); return Data() })
            XCTFail()
        } catch SSHFailure.blocked {}
        let bad = try HandshakeLab(1)
        do {
            try await entry.start(bad, approve: { true }, review: { _,_ in true }, password: { Data("bad".utf8) })
            XCTFail()
        } catch SSHFailure.rejected {}
        let cancelled = await wire.events
        let rejected = await bad.events
        XCTAssertEqual(cancelled, ["close"])
        XCTAssertEqual(rejected, ["handshake","login","close"])
    }
}
