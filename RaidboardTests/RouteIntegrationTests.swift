// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
import os
@testable import Raidboard

extension ConnectedToolsTests {
    func testWakeNeedsTapAndStopsAfterReplyOrRetirement() async throws {
        let wire = try ChannelFixture([1])
        let env = try await environment(wire)
        let plan = WakePlan(discovered: [.init(name: "eth0", ipAddress: nil, macAddress: "02:00:00:00:00:01")])
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let model = LocalWakeModel(env, timeout: .milliseconds(50)) { _, lease in
            sent.withLock { $0 += 1 }
            return lease.valid
        }
        model.connected { plan }
        try await waitUntil { model.state == .ready }
        let restored = LocalWakeModel(env) { _, _ in false }
        restored.restore()
        try await waitUntil { restored.state == .ready }
        XCTAssertEqual(sent.withLock { $0 }, 0)
        restored.wake()
        try await waitUntil { restored.state == .noHomeNetwork }
        model.wake()
        model.wake()
        try await waitUntil { model.state == .waiting }
        try await waitUntil { model.state == .noAnswer }
        model.wake()
        try await waitUntil { model.state == .waiting }
        model.connected { plan }
        try await Task.sleep(for: .milliseconds(70))
        XCTAssertEqual(model.state, .ready)
        model.end()
        model.wake()
        XCTAssertEqual(sent.withLock { $0 }, 2)
        XCTAssertEqual(model.state, .unavailable)
    }

    func testHomeTriesSecondReadOnceOnlyForReachability() async throws {
        let env = try await environment(ChannelFixture([1]))
        let remote = ServerCertificate(endpoint: try ServerEndpoint("https://remote.invalid"),
            fingerprint: Array(repeating: "CD", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let profile = try await vault.changeAlternate(env.target.server, .attach(remote, Data(UUID().uuidString.utf8)))
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for reason: ReadFailure in [.resolution, .connectionLost, .unavailable, .denied, .certificateChanged, .identity] {
            let hits = OSAllocatedUnfairLock(initialState: [String]())
            let home = ServerHome(store: vault, defaults: defaults, observe: ServerPathWatch.immediate) { target, _ in
                hits.withLock { $0.append(target.url.host ?? "") }
                throw reason
            }
            home.choose(try ReadingTarget(profile))
            try await waitUntil { !home.connecting }
            if [.resolution, .connectionLost, .unavailable].contains(reason) {
                XCTAssertEqual(hits.withLock { $0 }, ["lab.invalid","remote.invalid"])
                XCTAssertTrue(home.unreachable)
            } else {
                XCTAssertEqual(hits.withLock { $0 }, ["lab.invalid"])
                XCTAssertNil(home.shown)
            }
            home.stop()
        }
    }
}
