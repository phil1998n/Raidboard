// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

actor ChannelFixture: ToolChannel {
    var keys: [SSHKey]
    var rejected = false
    var refused = false
    var logins = 0, closures = 0
    var written = Data()
    var chunks = [Data]()
    var answer: (@Sendable (ShareJob) async throws -> ShareResult)?
    func responding(_ answer: @escaping @Sendable (ShareJob) async throws -> ShareResult) { self.answer = answer }
    func rejectOnce() { rejected = true }
    func refuseOnce() { refused = true }
    func output(_ chunk: Data) { chunks.append(chunk) }
    init(_ sequence: [UInt8]) throws {
        keys = try sequence.map { byte in
            try SSHKey(Data([0,0,0,11]) + Data("ssh-ed25519".utf8) + Data([0,0,0,32]) + Data(repeating: byte, count: 32))
        }
    }
    func negotiate(_ host: SSHHost, pinned: SSHKey?) throws -> SSHKey {
        if refused { refused = false; throw SSHFailure.refused }
        if keys.count > 1 { return keys.removeFirst() }
        return try XCTUnwrap(keys.first)
    }
    func authenticate(_ login: SSHLogin) throws { throw SSHFailure.rejected }
    func authenticate(_ password: Data) throws {
        logins += 1
        if rejected { rejected = false; throw SSHFailure.rejected }
    }
    func open(_ destination: SSHDestination) {}
    func disconnect() { closures += 1 }
    func read() -> Data? { chunks.isEmpty ? Data() : chunks.removeFirst() }
    func write(_ data: Data) { written += data }
    func resize(columns: Int, rows: Int) {}
    func files(_ job: ShareJob, confirmed: Bool) async throws -> ShareResult {
        guard let answer else { throw SSHFailure.invalid }
        return try await answer(job)
    }
}

@MainActor
final class ConnectedToolsTests: XCTestCase {
    let vault = DeviceKeychain(profileNamespace: UUID())

    func environment(_ wire: ChannelFixture) async throws -> ToolEnvironment {
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://lab.invalid"),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let saved = try SavedServer(name: "Files", certificate: cert, identity: .init(id: "info:local", hostname: "Test Lab"))
        try await vault.write(saved, key: Data(UUID().uuidString.utf8), replacing: nil)
        return ToolEnvironment(target: try ReadingTarget(saved), vault: vault, approve: { true }, channel: { _ in wire })
    }

    override func tearDown() async throws {
        for row in try await vault.profiles() {
            await ServerToolbox.forget(row, in: vault)
            try await vault.removeProfile(row)
        }
    }

    func waitUntil(_ condition: () async -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<300 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", file: file, line: line)
        throw CancellationError()
    }

    func testPinReplacementRechecksThirdKeyAndRejectsLateLogin() async throws {
        let wire = try ChannelFixture([1,2,3,3])
        let env = try await environment(wire)
        let keys = await wire.keys
        try await vault.confirmSSH(keys[0], profile: env.target.server.id)
        _ = try await wire.negotiate(SSHHost(env.target), pinned: nil)
        let tools = ConnectedTools(env)
        let model = tools.terminal(.server)
        model.connect()
        for key in keys[1...2] {
            try await waitUntil { model.stage == .confirmHost(.init(text: key.fingerprint, algorithm: key.algorithm, changed: true)) }
            model.signIn(password: UUID().uuidString)
            let count = await wire.logins
            XCTAssertEqual(count, 0)
            model.trustHost()
        }
        try await waitUntil { model.stage == .login(rejected: false) }
        let pin = try await vault.sshPin(env.target.server.id)
        XCTAssertEqual(pin, keys[2])
        tools.end()
        model.signIn(password: UUID().uuidString)
        try await waitUntil { await wire.closures == 3 }
        let count = await wire.logins
        XCTAssertEqual(count, 0)
    }

    func testReviewCancellationEndsHandshake() async throws {
        let wire = try ChannelFixture([1])
        let env = try await environment(wire)
        let tools = ConnectedTools(env)
        let model = tools.files()
        model.connect()
        try await waitUntil { if case .confirmHost = model.stage { return true }; return false }
        model.close()
        model.close()
        model.trustHost()
        try await waitUntil { await wire.closures == 1 }
        let pin = try await vault.sshPin(env.target.server.id)
        XCTAssertNil(pin)
    }

    func testPortPasswordRetryTerminalIOAndForget() async throws {
        let wire = try ChannelFixture([1])
        let env = try await environment(wire)
        let tools = ConnectedTools(env)
        let model = tools.terminal(.server)
        await wire.refuseOnce()
        model.connect()
        try await waitUntil { model.stage == .failed(.refused) }
        model.use(port: 65536)
        XCTAssertEqual(model.port, 22)
        model.use(port: 2202)
        XCTAssertEqual(tools.files().port, 2202)
        try await waitUntil { if case .confirmHost = model.stage { return true }; return false }
        model.trustHost()
        try await waitUntil { model.stage == .login(rejected: false) }
        await wire.rejectOnce()
        model.signIn(password: UUID().uuidString)
        try await waitUntil { model.stage == .login(rejected: true) }
        model.signIn(password: UUID().uuidString)
        try await waitUntil { model.stage == .open }
        await wire.output(Data("Hi\u{1b}[?1h".utf8))
        try await waitUntil { model.frame.lines.first?.text == "Hi" }
        model.type("c", control: true, alternate: false)
        model.press(.up, control: false, alternate: false)
        try await waitUntil { await wire.written == Data([3,27,79,65]) }
        tools.end()
        XCTAssertTrue(model.frame.lines.isEmpty)
        let wake = SecretKey(profile: env.target.server.id, kind: .wake)
        try await vault.put(Data([1]), for: wake)
        await ServerToolbox.forget(env.target.server, in: vault)
        let pin = try await vault.sshPin(env.target.server.id)
        let mac = try await vault.get(wake)
        XCTAssertNil(pin)
        XCTAssertNil(mac)
        XCTAssertEqual(model.port, 22)
    }
}
