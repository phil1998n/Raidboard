// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

extension ConnectedToolsTests {
    func testFreshLoginAfterRouteLossRequiresFreshVerifiedPath() async throws {
        let wire = try ChannelFixture([1])
        let env = try await environment(wire)
        let first = ServerPathWatch(source: ServerPathWatch.immediate, onLoss: {})
        let next = ServerPathWatch(source: ServerPathWatch.immediate, onLoss: {})
        let tools = ConnectedTools(env)
        defer { tools.end(); first.stop(); next.stop() }
        tools.connected(first, probe: { _, _ in throw ReadFailure.unavailable })
        let model = tools.terminal(.server)
        first.signal()
        model.connect()
        try await waitUntil { model.stage != .connecting }
        XCTAssertEqual(model.stage, .ended(noShell: false))
        tools.connected(next, probe: { _, _ in throw ReadFailure.unavailable })
        model.connect()
        try await waitUntil { model.stage != .connecting }
        guard case .confirmHost = model.stage else { return XCTFail("New route not available") }
    }

    func testLostPathWhileLoginSheetIsOpenNeverSendsPassword() async throws {
        let wire = try ChannelFixture([1])
        let env = try await environment(wire)
        let path = ServerPathWatch(source: ServerPathWatch.immediate, onLoss: {})
        defer { path.stop() }
        let tools = ConnectedTools(env)
        defer { tools.end() }
        tools.connected(path, probe: { _, _ in throw ReadFailure.unavailable })
        let model = tools.terminal(.server)
        model.connect()
        try await waitUntil { if case .confirmHost = model.stage { return true }; return false }
        model.trustHost()
        try await waitUntil { model.stage == .login(rejected: false) }
        path.signal()
        XCTAssertFalse(path.valid)
        model.signIn(password: UUID().uuidString)
        try await waitUntil { model.stage != .connecting }
        let count = await wire.logins
        XCTAssertEqual(count, 0)
        XCTAssertEqual(model.stage, .ended(noShell: false))
    }

    func testViewOnlyAfterHandshakeBlocksFileLoginAndRemembersNoSecret() async throws {
        let defaults = UserDefaults.standard
        let key = "server.viewOnly"
        let previous = defaults.object(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        let wire = try ChannelFixture([1])
        let tools = ConnectedTools(try await environment(wire))
        defer { tools.end() }
        let model = tools.files()
        model.connect()
        try await waitUntil { if case .confirmHost = model.stage { return true }; return false }
        model.trustHost()
        try await waitUntil { model.stage == .login(rejected: false) }
        defaults.set(true, forKey: key)
        model.signIn(password: UUID().uuidString)
        try await waitUntil { model.stage == .failed(.viewOnly) }
        let count = await wire.logins
        XCTAssertEqual(count, 0)
    }
}
