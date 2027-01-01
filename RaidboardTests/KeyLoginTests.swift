// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

/// The keys and counters of one server, shared by all of its connections.
actor KeyServer {
    var keys = Set<Data>()
    var passwords = 0, signatures = 0, approvals = 0
    var stubborn = false
    func approve() -> Bool { approvals += 1; return true }
    func password() { passwords += 1 }
    func forgetKeys() { keys = [] }
    func refuseKeys() { stubborn = true }
    func accepts(_ login: SSHLogin) throws -> Bool {
        guard !stubborn, keys.contains(login.blob) else { return false }
        signatures += try login.sign(Data("session".utf8)).isEmpty ? 0 : 1
        return true
    }
    func run(_ order: SSHKeyOrder) throws {
        _ = try order.command()
        func blob(_ line: String) throws -> Data { try XCTUnwrap(Data(base64Encoded: String(line.split(separator: " ")[1]))) }
        switch order {
        case .install(let line): keys.insert(try blob(line))
        case .remove(let line): keys.remove(try blob(line))
        case .check: break
        }
    }
}

actor KeyChannel: ToolChannel {
    let server: KeyServer
    private var reply: [Data] = []
    private var errand = false
    init(_ server: KeyServer) { self.server = server }
    func negotiate(_ host: SSHHost, pinned: SSHKey?) throws -> SSHKey {
        try SSHKey(Data([0,0,0,11]) + Data("ssh-ed25519".utf8) + Data([0,0,0,32]) + Data(repeating: 5, count: 32))
    }
    func authenticate(_ password: Data) async throws { await server.password() }
    func authenticate(_ login: SSHLogin) async throws {
        guard try await server.accepts(login) else { throw SSHFailure.rejected }
    }
    func open(_ destination: SSHDestination) async throws {
        guard case .key(let order) = destination else { return }
        errand = true
        try await server.run(order)
        reply = [Data("raidboard".utf8), Data(), Data("-ok\n".utf8)]
    }
    func read() -> Data? { reply.isEmpty ? (errand ? nil : Data()) : reply.removeFirst() }
    func write(_ data: Data) {}
    func resize(columns: Int, rows: Int) {}
    func files(_ job: ShareJob, confirmed: Bool) throws -> ShareResult { .entries([]) }
    func disconnect() {}
}

@MainActor
final class KeyLoginTests: XCTestCase {
    private let vault = DeviceKeychain(profileNamespace: UUID())
    private let server = KeyServer()

    private func tools() async throws -> (ConnectedTools, SavedServer) {
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://lab.invalid"),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let saved = try SavedServer(name: "Keys", certificate: cert, identity: .init(id: "info:local", hostname: "Test Lab"))
        try await vault.write(saved, key: Data(UUID().uuidString.utf8), replacing: nil)
        return (ConnectedTools(ToolEnvironment(target: try ReadingTarget(saved), vault: vault,
                                               approve: { [server] in await server.approve() },
                                               channel: { [server] _ in KeyChannel(server) })), saved)
    }

    override func tearDown() async throws {
        for row in try await vault.profiles() {
            await ServerToolbox.forget(row, in: vault)
            try await vault.removeProfile(row)
        }
    }

    private func wait(_ condition: () async -> Bool, line: UInt = #line) async throws {
        for _ in 0..<300 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", line: line)
        throw CancellationError()
    }

    private func turnOn(_ key: any KeyLoginModel) async throws {
        key.turnOn()
        try await wait { if case .confirmHost = key.connection?.stage { return true }; return false }
        key.connection?.trustHost()
        try await wait { key.connection?.stage == .login(rejected: false) }
        key.connection?.signIn(password: UUID().uuidString)
    }

    func testKeyReplacesThePasswordUntilItIsTurnedOff() async throws {
        let (tools, saved) = try await tools()
        let key = try XCTUnwrap(tools.keyLogin)
        try await turnOn(key)
        try await wait { key.step == .done }
        XCTAssertTrue(key.active)
        var passwords = await server.passwords, approvals = await server.approvals
        XCTAssertEqual([passwords, approvals], [1, 1])

        // The key asks the owner itself. No second question and no password.
        let terminal = tools.terminal(.server)
        terminal.connect()
        try await wait { terminal.stage == .open }
        terminal.close()
        passwords = await server.passwords; approvals = await server.approvals
        XCTAssertEqual([passwords, approvals], [1, 1])

        key.turnOff()
        try await wait { key.step == .done }
        XCTAssertFalse(key.active)
        let left = await server.keys, kept = try await vault.sshIdentity(saved.id)
        XCTAssertTrue(left.isEmpty)
        XCTAssertNil(kept)
        let files = tools.files()
        files.connect()
        try await wait { files.stage == .login(rejected: false) }
        files.close()
    }

    func testForgottenKeyFallsBackToApprovedPassword() async throws {
        let (tools, _) = try await tools()
        let key = try XCTUnwrap(tools.keyLogin)
        try await turnOn(key)
        try await wait { key.step == .done }
        await server.forgetKeys()
        let terminal = tools.terminal(.server)
        terminal.connect()
        try await wait { terminal.stage == .login(rejected: false) }
        XCTAssertTrue((terminal as? RootConnection)?.keyRejected == true)
        let approvals = await server.approvals
        XCTAssertEqual(approvals, 2)
        terminal.signIn(password: UUID().uuidString)
        try await wait { terminal.stage == .open }
        terminal.close()
        key.forget()
        try await wait { key.step == .done && !key.active }
    }

    func testRefusedKeyIsNeverKeptAndAnotherTryUsesTheSameOne() async throws {
        let (tools, saved) = try await tools()
        let key = try XCTUnwrap(tools.keyLogin)
        await server.refuseKeys()
        try await turnOn(key)
        try await wait { key.step == .failed(.refused) }
        XCTAssertFalse(key.active)
        let kept = try await vault.sshIdentity(saved.id)
        XCTAssertNil(kept)
        key.turnOn()
        try await wait { key.connection?.stage == .login(rejected: false) }
        key.connection?.signIn(password: UUID().uuidString)
        try await wait { key.step == .failed(.refused) }
        let count = await server.keys.count
        XCTAssertEqual(count, 1)
    }

    func testCancellingLeavesNothingBehind() async throws {
        let (tools, saved) = try await tools()
        let key = try XCTUnwrap(tools.keyLogin)
        key.turnOn()
        try await wait { if case .confirmHost = key.connection?.stage { return true }; return false }
        key.close()
        XCTAssertEqual(key.step, .idle)
        let kept = try await vault.sshIdentity(saved.id), count = await server.keys.count
        XCTAssertNil(kept)
        XCTAssertEqual(count, 0)
    }
}
