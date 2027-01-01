// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
import os
@testable import Raidboard

private func pluginFixture(on: Bool = false) throws -> PluginReading {
    let now = Int64(Date().timeIntervalSince1970)
    let line = """
    {"schema":1,"version":"test","time":\(now),"interval":300,
     "features":{"discovery":{"state":"\(on ? "ok" : "off")"},"schedule":{"state":"ok"},"gpu":{"state":"ok"},"zfs":{"state":"ok"}},
     "gpu":[{"name":"Lab","load":17,"asleep":false,"memoryUsed":512,"temperature":35.5,"fanPercent":12.7}],
     "zfs":{"cache":{"size":12345,"hitPercent":93},"pools":[{"name":"work","state":"ONLINE","faulty":2,"errors":"devices"}]},
     "schedule":{"zone":"Europe/Berlin","plans":[{"id":"0123456789abcdef","action":"container_restart",
       "target":"notes","time":"17:07","days":[1,4,7],"enabled":true,"skipped":false,"next":2000000000,
       "last":{"time":1700000000,"outcome":"skipped"}}]}}
    """
    return .active(try PluginValues(status: Data(line.utf8), features: [.gpu, .zfs], now: now, histories: [:], array: nil))
}

extension ConnectedToolsTests {
    func testPluginPageExpirationTimezoneAndAllAllowedForms() throws {
        guard case .active(let values) = try pluginFixture() else { return XCTFail() }
        let page = values.page(now: values.timestamp + 599)
        XCTAssertTrue(values.page(now: values.timestamp + 600).stale)
        XCTAssertEqual(page.zone.identifier, "Europe/Berlin")
        XCTAssertEqual(page.graphics.first?.fanPercent, 13)
        XCTAssertEqual(page.cacheBytes, 12345)
        XCTAssertEqual(page.pools.first?.healthy, false)
        var plan = try XCTUnwrap(page.plans.first)
        XCTAssertEqual(plan.lastResult, .skipped)
        let save = try PluginChange(.save(plan), page: page)
        XCTAssertEqual(save.fields["job"], "container_restart")
        XCTAssertEqual(save.fields["days"], "1,4,7")
        XCTAssertEqual(save.fields["time"], "17:07")
        XCTAssertTrue(save.confirmed(by: page))
        XCTAssertEqual(try PluginChange(.enable(plan, false), page: page).fields["value"], "0")
        XCTAssertEqual(try PluginChange(.skip(plan, true), page: page).fields["next"], "2000000000")
        XCTAssertEqual(try PluginChange(.remove(plan), page: page).fields["action"], "plan_remove")
        XCTAssertThrowsError(try PluginChange(.setting(.gpu, false), page: page))
        plan.days = []
        plan.date = ISO8601DateFormatter().date(from: "2099-01-03T23:00:00Z")
        XCTAssertEqual(try PluginChange(.save(plan), page: page).fields["date"], "2099-01-04")
        plan.id = "../bad"
        XCTAssertThrowsError(try PluginChange(.save(plan), page: page))
    }

    func testPluginLoginAndConfirmedStateThroughModel() async throws {
        let changes = OSAllocatedUnfairLock(initialState: 0)
        let plugin = LivePlugin(approve: { true })
        plugin.connect(read: { try pluginFixture(on: changes.withLock { $0 == 1 }) }, write: { action, _ in
            guard action.fields == ["action":"setting","name":"discovery","value":"1"] else { throw ReadFailure.invalid }
            changes.withLock { $0 += 1 }
        })
        try await waitUntil { !plugin.busy }
        plugin.set(.discovery, on: true)
        try await waitUntil { plugin.signIn?.stage == .login(rejected: false) }
        plugin.signIn?.close()
        XCTAssertEqual(changes.withLock { $0 }, 0)
        plugin.set(.discovery, on: true)
        try await waitUntil { plugin.signIn?.stage == .login(rejected: false) }
        plugin.signIn?.signIn(password: UUID().uuidString)
        try await waitUntil { !plugin.busy }
        guard case .ready(let page) = plugin.state else { return XCTFail() }
        XCTAssertTrue(page.works(.discovery))
        XCTAssertNil(plugin.problem)
        XCTAssertNil(plugin.signIn)
        XCTAssertEqual(changes.withLock { $0 }, 1)
        plugin.stop()
    }

    func testWebSessionTakesLastCookieAndNeverRepeatsLostPost() async throws {
        guard case .active(let values) = try pluginFixture() else { return XCTFail() }
        let action = try PluginChange(.setting(.discovery, true), page: values.page(now: values.timestamp))
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://web.invalid"),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let web = PluginWeb(certificate: cert, check: {})
        for lost in [false,true] {
            let paths = OSAllocatedUnfairLock(initialState: [String]())
            let id = UUID().uuidString
            let token = id.replacingOccurrences(of: "-", with: "")
            do {
                try await web.submit(action, password: Data(UUID().uuidString.utf8)) { req in
                    guard let url = req.url, url.host == "web.invalid", url.scheme == "https" else { throw ReadFailure.identity }
                    paths.withLock { $0.append(url.path) }
                    if url.path == "/login" {
                        return .init(status: 302, cookie: "unraid_lab=one; Path=/, unraid_lab=\(id); Path=/", data: Data())
                    }
                    guard req.value(forHTTPHeaderField: "Cookie") == "unraid_lab=" + id else { throw ReadFailure.denied }
                    switch url.path {
                    case "/Tools": return .init(status: 200, cookie: nil, data: Data("csrf_token = '\(token)'".utf8))
                    case "/plugins/raidboard/include/action.php":
                        let body = String(decoding: req.httpBody ?? Data(), as: UTF8.self)
                        guard req.httpMethod == "POST", body.contains("csrf_token=" + token),
                              body.contains("raidboard_token=" + token) else { throw ReadFailure.invalid }
                        if lost { throw ReadFailure.connectionLost }
                        return .init(status: 200, cookie: nil, data: Data(#"{"ok":true}"#.utf8))
                    case "/logout": return .init(status: 302, cookie: nil, data: Data())
                    default: throw ReadFailure.invalid
                    }
                }
                XCTAssertFalse(lost)
            } catch ReadFailure.connectionLost { XCTAssertTrue(lost) }
            XCTAssertEqual(paths.withLock { $0 }, ["/login","/Tools","/plugins/raidboard/include/action.php","/logout"])
        }
    }
}
