// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class MonitoringTests: XCTestCase {
    func testRateBoundariesReuseNeitherClockNorInterface() {
        let session = UUID()
        func row(_ time: Int64, _ incoming: Int64 = 6_000, _ outgoing: Int64 = 3_000,
                 _ name: String = "eth0", owner: UUID? = nil) -> InterfaceCounter {
            InterfaceCounter(session: owner ?? session, name: name, id: "n", milliseconds: time,
                             received: incoming, sent: outgoing)
        }
        let base = row(10_000, 1_000, 500)
        XCTAssertNil(row(20_000).rates(after: nil))
        XCTAssertEqual(row(20_000).rates(after: base)?.received, 500)
        XCTAssertEqual(row(20_000).rates(after: base)?.sent, 250)
        XCTAssertEqual(row(10_500).rates(after: base)?.received, 10_000)
        XCTAssertEqual(row(70_000).rates(after: base)?.received, 83)
        for t in [Int64.min, 9_999, 10_000, 10_499, 70_001, Int64.max] {
            XCTAssertNil(row(t).rates(after: base))
        }
        XCTAssertNil(row(20_000, 0).rates(after: base))
        XCTAssertNil(row(20_000, 6_000, 0).rates(after: base))
        XCTAssertNil(row(20_000, 6_000, 3_000, "br0").rates(after: base))
        XCTAssertNil(row(20_000, owner: UUID()).rates(after: base))
        XCTAssertNil(row(10_500, Int64.max).rates(after: base))
        XCTAssertEqual(row(11_000, Int64.max).rates(after: base)?.received, Int64.max - 1_000)
        XCTAssertNil(row(20_000).rates(after: row(10_000, -1)))
    }

    func testFiltersInterfacesAndPreservesAddresslessEthernet() throws {
        let rows = try DemoReader().interfaces()
        XCTAssertEqual(rows.map(\.name), ["br0", "eth0"])
        XCTAssertNil(rows.first?.speed)
        XCTAssertEqual(rows.first?.address, "192.0.2.10")
        XCTAssertEqual(rows.first?.rates?.received, 38_000_000)
        XCTAssertEqual(rows.last?.speed, 2500)
        XCTAssertNil(rows.last?.address)
        XCTAssertEqual(rows.last?.rates?.sent, 6_500_000)
    }

    func testRestrictedOrMixedResponsesCannotSupplyNetworkValues() throws {
        XCTAssertThrowsError(try DemoReader(profile: .studio).interfaces()) {
            XCTAssertEqual($0 as? ReadFailure, .denied)
        }
        let invalid = Data(#"{"errors":[{"message":"PRIVATE"}]}"#.utf8)
        XCTAssertThrowsError(try DemoReader(overrides: [.network: invalid]).interfaces()) {
            XCTAssertEqual($0 as? ReadFailure, .partial)
        }
        let first = try DemoReader(overrides: [.networkPrevious: invalid]).interfaces()
        XCTAssertEqual(first.count, 2)
        XCTAssertTrue(first.allSatisfy { $0.rates == nil })
        let bytes = try DemoReader().bytes(.network)
        let json = String(decoding: bytes, as: UTF8.self)
        let duplicate = Data(json.replacingOccurrences(of: "eth0", with: "br0").utf8)
        XCTAssertThrowsError(try DemoReader(overrides: [.network: duplicate]).interfaces())
        let foreign = Data(json.replacingOccurrences(of: "tower", with: "studio").utf8)
        XCTAssertThrowsError(try DemoReader(overrides: [.network: foreign]).interfaces())
    }

    private func ups(_ status: String, charge: Int = 80, watts: String = "88.6") throws -> PowerReport {
        let text = """
        {"name":"UPS","status":"\(status)","battery":{"chargeLevel":\(charge),"estimatedRuntime":600},
        "power":{"loadPercentage":20,"currentPower":\(watts)}}
        """
        return try JSONDecoder().decode(PowerReport.self, from: Data(text.utf8))
    }

    func testUPSStatusPrecedenceAndDisconnectedReadings() throws {
        for (raw, expected) in [("ONLINE", PowerReport.State.online), ("ONBATT", .onBattery),
                                ("ONBATT LOWBATT", .low), ("ONLINE REPLACEBATT", .replace),
                                ("Boosting", .unknown)] {
            let item = try ups(raw)
            XCTAssertEqual(item.state, expected)
            XCTAssertEqual(item.watts, 89)
            XCTAssertEqual(item.charge, 80)
            XCTAssertEqual(item.runtime, 600)
            XCTAssertEqual(item.load, 20)
        }
        let lost = try ups("ONBATT COMMLOST", charge: 100)
        XCTAssertEqual(lost.state, .disconnected)
        XCTAssertNil(lost.charge)
        XCTAssertNil(lost.runtime)
        XCTAssertNil(lost.load)
        XCTAssertNil(lost.watts)
    }

    func testMissingAndImpossibleReadingsDoNotBecomeZero() throws {
        XCTAssertEqual(try ups("ONLINE", charge: 0).charge, 0)
        XCTAssertNil(try ups("ONLINE", charge: 101).charge)
        XCTAssertNil(try ups("ONLINE", watts: "1e90").watts)
        XCTAssertNil(try ups("ONLINE", watts: "-1").watts)
        let missing = try JSONDecoder().decode(PowerReport.self, from: Data(#"{"status":"ONBATT"}"#.utf8))
        XCTAssertEqual(missing.state, .onBattery)
        XCTAssertNil(missing.charge)
        XCTAssertNil(missing.watts)
    }

    func testOneMissingReadPermissionDoesNotRemoveOtherMonitoring() async throws {
        let me = String(decoding: try DemoReader().bytes(.me), as: UTF8.self)
        for key in ["DOCKER", "VMS", "NETWORK", "UPS"] {
            let permissions = Data(me.replacingOccurrences(of: key, with: "UNRELATED").utf8)
            let reader = DemoReader(overrides: [.me: permissions])
            let value = try await reader.read()
            XCTAssertEqual(value.containers.count, key == "DOCKER" ? 0 : 8)
            XCTAssertEqual(value.machines.count, key == "VMS" ? 0 : 2)
            XCTAssertEqual(value.battery, key == "UPS" ? nil : 100)
            XCTAssertEqual(value.linkMbps, key == "NETWORK" ? nil : 2500)
            if key == "DOCKER" { XCTAssertThrowsError(try reader.usage(for: "docker:immich")) }
            else { XCTAssertNoThrow(try reader.usage(for: "docker:immich")) }
        }
    }

    func testDamagedSiblingDoesNotSuppressUPS() async throws {
        let bytes = try DemoReader().bytes(.services)
        let json = String(decoding: bytes, as: UTF8.self)
        for (old, new) in [(#""upsDevices": ["#, #""upsDevices": [{"status":null},"#),
                           (#""containers": ["#, #""containers": [{"id":false},"#),
                           (#""domains": ["#, #""domains": [null,"#)] {
            XCTAssertTrue(json.contains(old))
            let corrupted = Data(json.replacingOccurrences(of: old, with: new).utf8)
            let value = try await DemoReader(overrides: [.services: corrupted]).read()
            XCTAssertEqual(value.battery, 100)
            XCTAssertEqual(value.linkMbps, 2500)
        }
    }

    func testSubMillisecondRoundingCannotBypassBothBoundaries() throws {
        let json = String(decoding: try DemoReader().bytes(.network), as: UTF8.self)
        for (time, valid) in [("08:59:50.499600", false), ("08:59:50.500000", true),
                              ("09:00:50.000000", true), ("09:00:50.000400", false)] {
            let data = Data(json.replacingOccurrences(of: "09:00:00.000", with: time).utf8)
            let rows = try DemoReader(overrides: [.network: data]).interfaces()
            XCTAssertEqual(rows.first?.rates != nil, valid, time)
        }
    }
}
