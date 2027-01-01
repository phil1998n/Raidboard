// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerNavigationTests: XCTestCase {
    private func sample(_ changes: [String: String] = [:], denied: Set<String> = []) async throws -> Overview {
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        return try await ServerReader(endpoint: endpoint, key: Data("synthetic".utf8)) { request in
            let reply = try await SimulatorServer.reply(request)
            let fields = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any]
            var body = String(decoding: reply.data, as: UTF8.self)
            for (before, after) in changes { body = body.replacingOccurrences(of: before, with: after) }
            if let op = fields?["operationName"] as? String, denied.contains(op) {
                body = #"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#
            }
            return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
        }.read()
    }

    func testReconcileEveryTabIncludingHiddenRoutesWithoutRevivingRemovedIDs() async throws {
        let nav = ServerNavigation()
        let first = try await sample()
        nav.publish(first)
        nav[.overview] = [.alerts, .notice("n1", archived: false)]
        nav[.manage] = [.network]
        nav[.storage] = [.drive("d3")]
        nav[.containers] = [.container("docker:1")]
        nav[.machines] = [.machine("vm:1")]
        nav.publish(try await sample(["Laboratory event": "Different", "lab/image:v3": "lab/image:v5",
                                     "Lab Guest": "Renamed", #""currentPower":90"#: #""currentPower":91"#, "420000": "450000"]))
        XCTAssertEqual(nav[.overview], [.alerts, .notice("n1", archived: false)])
        XCTAssertEqual(nav[.storage], [.drive("d3")])
        XCTAssertEqual(nav[.manage], [.network])
        XCTAssertEqual(nav[.containers], [.container("docker:1")])
        XCTAssertEqual(nav[.machines], [.machine("vm:1")])
        nav.publish(try await sample([#""d3""#: #""d9""#, "vm:1": "vm:2", "docker:1": "docker:9"],
                                     denied: ["Network", "NotificationList"]))
        nav.publish(first)
        XCTAssertEqual(nav[.overview], [.alerts])
        for area in [DashboardArea.manage, .storage, .containers, .machines] {
            XCTAssertTrue(nav[area].isEmpty)
        }
    }

    func testInvalidIDArchiveScopeAndDenialRemoveOnlyAffectedDetails() async throws {
        let nav = ServerNavigation()
        nav.publish(try await sample())
        nav[.overview] = [.alerts, .notice("n1", archived: true)]
        XCTAssertEqual(nav[.overview], [.alerts])
        nav[.overview] = [.alerts, .notice("n1", archived: false)]
        nav[.manage] = [.shares, .share("s3")]
        nav[.storage] = [.share("s3")]
        nav.publish(try await sample([#""n1""#: #""""#], denied: ["Shares"]))
        XCTAssertEqual(nav[.overview], [.alerts])
        XCTAssertEqual(nav[.manage], [.shares])
        XCTAssertEqual(nav[.storage], [])
        nav[.storage] = [.share("s3")]
        XCTAssertTrue(nav[.storage].isEmpty)
        nav[.storage] = [.drive("c1")]
        nav[.overview] = [.drive("d3")]
        nav[.manage] = [.power("Lab UPS")]
        nav.publish(try await sample(["Lab UPS": "Other"], denied: ["Network"]))
        XCTAssertTrue(nav[.manage].isEmpty)
        XCTAssertEqual(nav[.storage], [.drive("c1")])
        XCTAssertEqual(nav[.overview], [.drive("d3")])
        nav[.manage] = [.network]
        XCTAssertTrue(nav[.manage].isEmpty)
    }

    func testPowerRequiresAnUnambiguousNameAcrossSnapshots() async throws {
        let nav = ServerNavigation()
        for name in ["", "  ", "Lab UPS"] {
            let reading = try await sample(["Lab UPS": name])
            nav.publish(reading)
            nav[.overview] = [.power(name)]
            XCTAssertEqual(nav[.overview], [.power(name)])
            nav.publish(reading)
            XCTAssertEqual(nav[.overview].isEmpty, name != "Lab UPS")
        }
        let twin = try await sample([#""upsDevices":["#: #""upsDevices":[{"name":"Lab UPS","status":"ONLINE"},"#])
        nav.publish(twin)
        XCTAssertTrue(nav[.overview].isEmpty)
        nav[.overview] = [.power("Lab UPS")]
        nav.publish(try await sample())
        XCTAssertTrue(nav[.overview].isEmpty)
        nav[.overview] = [.power("Lab UPS")]
        nav.publish(try await sample(denied: ["Ups"]))
        XCTAssertTrue(nav[.overview].isEmpty)
    }

    func testLateUpdateCannotReopenAPageAfterSwitchOrLoss() async throws {
        for loss in [true, false] {
            let store = DeviceKeychain(profileNamespace: UUID())
            let access = ServerAccess(store: store)
            access.select(try ServerEndpoint("https://dashboard.invalid"))
            await access.check(SimulatorServer.probe)?.value
            access.key = "synthetic"
            await access.read(.save("Lab"))?.value
            let path = try XCTUnwrap(access.path)
            let old = access.navigation
            old[.overview] = [.power("Lab UPS")]
            old[.manage] = [.alerts, .notice("n1", archived: false)]
            await access.startUpdates(path, probe: SimulatorServer.probe)?.value
            let run = try XCTUnwrap(access.updatesID)
            let snapshot = try XCTUnwrap(access.value)
            XCTAssertEqual(old[.overview], [.power("Lab UPS")])
            if loss { access.networkChanged(path) }
            else { access.select(try ServerEndpoint("https://lab.invalid")) }
            access.acceptUpdate(run, value: snapshot, stale: false)
            old[.overview] = [.power("Lab UPS")]
            XCTAssertTrue(old[.overview].isEmpty)
            XCTAssertTrue(old[.manage].isEmpty)
            XCTAssertNil(old.value)
            XCTAssertFalse(old === access.navigation)
            XCTAssertNil(access.value)
            access.reset()
            for item in try await store.profiles() { try await store.removeProfile(item) }
        }
    }
}
#endif
