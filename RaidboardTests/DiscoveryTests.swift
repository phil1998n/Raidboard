// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class DiscoveryTests: XCTestCase {
    private func record(_ address: String, port: Int = 443, version: String = "1",
                        https: String = "1", name: String = "Tower") -> LocalSuggestion? {
        LocalSuggestion(name: name, address: address, port: port,
                        txt: ["v": Data(version.utf8), "https": Data(https.utf8)])
    }

    func testAddressesAndUntrustedPluginFields() throws {
        for address in ["127.0.0.1", "172.15.255.255", "172.32.0.0", "169.254.10.1", "100.64.0.1",
                        "192.168.01.1", "10.1", "10.0.0.256", "10.0.0.1@host", "::1", "tower.local"] {
            XCTAssertNil(record(address))
        }
        for address in ["10.0.0.1", "172.16.0.1", "172.31.255.254", "192.168.0.1"] {
            XCTAssertEqual(record(address)?.address, "https://" + address)
            XCTAssertNil(record(address, port: 0))
            XCTAssertNil(record(address, port: 65536))
            XCTAssertNil(record(address, version: "2"))
            XCTAssertNil(record(address, https: "yes"))
            XCTAssertEqual(record(address, https: "0")?.address, "http://" + address + ":443")
        }
        let item = try XCTUnwrap(record("10.0.0.1", port: 8443, name: " \u{202e}Lab\n" + String(repeating: "x", count: 60)))
        XCTAssertEqual(item.name, "Lab" + String(repeating: "x", count: 37))
        XCTAssertEqual(item.address, "https://10.0.0.1:8443")
    }

    func testServiceTargetCannotReplaceTheCheckedPeer() {
        func suggested(_ host: String?, ip: String = "10.1.2.3", encrypted: String = "1") -> LocalSuggestion? {
            LocalSuggestion(name: "not-an-authority.local", address: ip, port: 5443,
                            txt: ["v": Data("1".utf8), "https": Data(encrypted.utf8)], resolvedHost: host)
        }
        let valid = suggested("Lab-Tower.LOCAL.")
        XCTAssertEqual(valid?.address, "https://10.1.2.3:5443")
        XCTAssertEqual(valid?.ip, "10.1.2.3")
        XCTAssertEqual(suggested("tower.local")?.address, "https://10.1.2.3:5443")
        for host in [nil, "", "192.168.10.5", "other.invalid", "host.local.evil.", "tower.local..",
                     "host.local:443", "bad@tower.local", "a.b.local", "a\u{202E}.local", "bad-.local",
                     "-bad.local", "server.local/path", "abc.local?x", "abc_local.local", "tést.local"] {
            XCTAssertEqual(suggested(host)?.address, "https://10.1.2.3:5443")
        }
        XCTAssertNil(suggested("tower.local.", ip: "203.0.113.1"))
        XCTAssertEqual(suggested("tower.local.", encrypted: "0")?.address, "http://10.1.2.3:5443")
    }

    func testLimitDuplicateWithdrawalAndLateCallbacks() throws {
        var list = DiscoveryList()
        let id = list.start()
        for i in 1...14 { list.set(record("10.0.0.\(i)"), for: "\(i)", session: id) }
        XCTAssertEqual(list.results.count, 10)
        list.set(record("10.0.0.1"), for: "duplicate", session: id)
        list.set(nil, for: "1", session: id)
        XCTAssertTrue(list.results.contains { $0.address == "https://10.0.0.1" })
        list.set(nil, for: "duplicate", session: id)
        XCTAssertFalse(list.results.contains { $0.address == "https://10.0.0.1" })
        list.stop()
        list.set(record("10.0.0.2"), for: "late", session: id)
        XCTAssertTrue(list.results.isEmpty)
        let next = list.start()
        list.set(record("10.0.0.1"), for: "same", session: next)
        list.set(nil, for: "same", session: id)
        XCTAssertEqual(list.results.count, 1)
    }
}
