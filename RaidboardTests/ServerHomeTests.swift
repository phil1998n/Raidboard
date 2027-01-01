// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerHomeTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())
    private let suite = "ServerHomeTests." + UUID().uuidString

    private func connected() async throws -> ServerHome {
        let home = ServerHome(store: store, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
                              observe: ServerPathWatch.immediate)
        home.add()
        home.access.select(try ServerEndpoint("https://dashboard.invalid"))
        await home.access.check(SimulatorServer.probe)?.value
        home.access.key = "synthetic"
        await home.access.read(.save("Office"))?.value
        home.accepted()
        XCTAssertEqual(home.shown?.live, true)
        // Without an implementation no tool may be offered.
        XCTAssertNil(home.tools)
        return home
    }

    private func clean(_ home: ServerHome) async throws {
        home.stop()
        for row in try await store.profiles() { try await store.removeProfile(row) }
        UserDefaults().removePersistentDomain(forName: suite)
    }

    func testPauseKeepsReadingsAndPageButLocksEveryAction() async throws {
        let home = try await connected()
        let screen = home.dashboard
        home.area = .containers
        let item = try XCTUnwrap(home.access.value?.containers.first)
        home.access.navigation[.containers] = [.container(item.id)]
        let run = try XCTUnwrap(home.access.updates)

        home.pause()
        let kept = try XCTUnwrap(home.shown)
        XCTAssertNil(home.access.value)
        XCTAssertFalse(kept.live)
        XCTAssertNotNil(kept.readAt)
        XCTAssertEqual(kept.value.containers.first?.id, item.id)
        XCTAssertEqual(kept.navigation[.containers], [.container(item.id)])
        XCTAssertFalse(run.ready(for: .containers(.restart, [item])))
        run.propose(.containers(.restart, [item]))
        XCTAssertNil(run.confirmation)

        let server = try XCTUnwrap(home.target?.server)
        try home.access.choose(server, alternate: false)
        XCTAssertNotNil(home.shown)
        await home.access.check(SimulatorServer.probe)?.value
        await home.access.read(.saved)?.value
        home.accepted()
        XCTAssertEqual(home.shown?.live, true)
        XCTAssertEqual(home.dashboard, screen)
        XCTAssertEqual(home.area, .containers)
        XCTAssertEqual(home.access.navigation[.containers], [.container(item.id)])
        try await clean(home)
    }

    func testLeavingTheServerDropsKeptReadings() async throws {
        let home = try await connected()
        let screen = home.dashboard
        home.area = .storage
        home.pause()
        XCTAssertNotNil(home.shown)
        home.demo()
        XCTAssertNil(home.shown)
        XCTAssertEqual(home.area, .overview)
        XCTAssertNotEqual(home.dashboard, screen)
        try await clean(home)
    }

    func testRejectedKeyNeverLeavesOldReadingsOnScreen() async throws {
        let home = try await connected()
        home.pause()
        XCTAssertNotNil(home.shown)
        // A disconnect is only handled for a running page.
        home.start()
        home.disconnected(.denied)
        XCTAssertNil(home.shown)
        try await clean(home)
    }
}
#endif
