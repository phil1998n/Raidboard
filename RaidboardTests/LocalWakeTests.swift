// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
import os
@testable import Raidboard

@MainActor
final class LocalWakeTests: XCTestCase {
    let wifi = WakeLink(index: 4, ip: 0xc0a8020a, mask: 0xfffffe00)

    func testInvalidGroupMixedSeparatorAndDuplicatesFail() throws {
        for input in ["0","00:00:00:00:00:00","ff:ff:ff:ff:ff:ff","01:00:00:00:00:01",
                      "ac:11-22-33-44-55", "a:c1122334455","+a1122334455", "aabbccddeeff,AA-BB-CC-DD-EE-FF"] {
            XCTAssertThrowsError(try WakePlan(manual: input), input)
        }
        let empty = try WakePlan(manual: "")
        XCTAssertTrue(empty.manual)
        XCTAssertTrue(empty.addresses.isEmpty)
    }

    func testDiscoveryDropsBridgesWithoutIPAndVirtualInterfacesAndKeepsFourDistinct() {
        let source = ["docker0","br0","eth1","eth2","bond0","eth3","eth4","eth5"]
        let plan = WakePlan(discovered: source.enumerated().map { n, name in
            .init(name: name, ipAddress: name == "bond0" ? "192.0.2.1" : nil,
                  macAddress: "02:22:33:44:55:0\(n == 3 ? 2 : n)")
        })
        XCTAssertEqual(plan.addresses.map { $0.bytes.last! }, [2,4,5,6])
    }

    func testNoBroadcastOnPointToPointOrMalformedSubnet() {
        XCTAssertEqual(wifi.broadcast, 0xc0a803ff)
        for mask: UInt32 in [0,0xfffffffe,0xffffffff,0xff00ff00] {
            XCTAssertNil(WakeLink(index: 4, ip: wifi.ip, mask: mask).broadcast)
        }
    }

    func testEntryPointSendsOnlyMagicPacketToBothBroadcastsAndBothPortsThreeTimes() async throws {
        let seen = OSAllocatedUnfairLock(initialState: [String]())
        let plan = try WakePlan(manual: "AC-11-22-33-44-55")
        let bytes = Data([UInt8](repeating: 0xff, count: 6) +
            Array(repeating: [UInt8](arrayLiteral: 0xac,17,34,51,68,85), count: 16).flatMap { $0 })
        let sender = WakeSender(links: { [wifi] in [wifi] }, transmit: { link, host, port, payload in
            XCTAssertEqual(payload, bytes)
            seen.withLock { $0.append("\(link.index)-\(host)-\(port)") }
            return port == 7
        }, pause: {})
        let ok = try await sender.wake(plan, allowed: { true })
        XCTAssertTrue(ok)
        let results = seen.withLock { $0 }
        XCTAssertEqual(results.count, 12)
        for host: UInt32 in [0xc0a803ff,.max] {
            for port in [7,9] { XCTAssertEqual(results.filter { $0 == "4-\(host)-\(port)" }.count, 3) }
        }
    }

    func testViewOnlyAndRevocationStopBeforeAnyFurtherWrite() async throws {
        let sent = OSAllocatedUnfairLock(initialState: 0)
        let plan = try WakePlan(manual: "ac1122334455")
        let sender = WakeSender(links: { [wifi] in [wifi] }, transmit: { _,_,_,_ in
            sent.withLock { $0 += 1 }
            return true
        }, pause: {})
        do { _ = try await sender.wake(plan, allowed: { false }); XCTFail() } catch ReadFailure.denied {}
        XCTAssertEqual(sent.withLock { $0 }, 0)
        do { _ = try await sender.wake(plan, allowed: { sent.withLock { $0 == 0 } }); XCTFail() } catch ReadFailure.denied {}
        XCTAssertEqual(sent.withLock { $0 }, 1)
    }
}
