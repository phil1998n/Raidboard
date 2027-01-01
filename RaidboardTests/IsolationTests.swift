// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class IsolationTests: XCTestCase {
    private func reader(_ op: ReadOperation, replacing original: String, with replacement: String) throws -> DemoReader {
        let input = String(decoding: try DemoReader().bytes(op), as: UTF8.self)
        XCTAssertTrue(input.contains(original))
        return DemoReader(overrides: [op: Data(input.replacingOccurrences(of: original, with: replacement).utf8)])
    }

    func testInvalidAPIStaysGated() {
        for api in ["4.37.6+.", "4.37.6+a..b", "4.37.6+.v"] {
            XCTAssertFalse(ServerVersion.allowsTemperatures(api))
        }
    }

    func testDiskCountersAreIndependentWhenBothFit() async throws {
        let invalid = try reader(.array, replacing: #""fsFree": 2929687500"#, with: #""fsFree": 4000000000"#)
        let view = try await invalid.read()
        XCTAssertEqual(view.disks.first?.free, 4_000_000_000 * 1024)
        XCTAssertEqual(view.disks.first?.used, 8_789_062_500 * 1024)
    }

    func testOptionalFailuresDoNotDiscardCore() async throws {
        let partial = Data(#"{"errors":[{"message":"PRIVATE"}],"data":{"metrics":{}}}"#.utf8)
        let result = try await DemoReader(overrides: [.temperatures: partial, .services: partial]).read()
        XCTAssertEqual(result.free, 23_000_000_000_000)
        XCTAssertNil(result.cpuCelsius)
        XCTAssertTrue(result.containers.isEmpty)
    }

    func testLimitedProfileKeepsCoreAndHidesExtras() async throws {
        let access = Data(#"{"extensions":{"fixtureProfile":"tower"},"data":{"me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]}]}}}"#.utf8)
        let result = try await DemoReader(overrides: [.me: access]).read()
        XCTAssertEqual(result.disks.count, 5)
        XCTAssertTrue(result.machines.isEmpty)
        XCTAssertNil(result.linkMbps)
    }

    func testDockerOfflineLeavesVMs() async throws {
        let value = try await reader(.services, replacing: #""docker": {"#, with: #""docker": null, "ignored": {"#).read()
        XCTAssertTrue(value.containers.isEmpty)
        XCTAssertEqual(value.machines.count, 2)
    }

    func testDisconnectedUPSDoesNotShowFullBattery() async throws {
        let result = try await reader(.services, replacing: "ONLINE", with: "COMMLOST").read()
        XCTAssertNil(result.battery)
    }

    func testVMIdleIsRunning() async throws {
        let value = try await reader(.services, replacing: #""SHUTOFF""#, with: #""IDLE""#).read()
        XCTAssertTrue(value.machines.last?.running == true)
    }

    func testUnreadableUPSDoesNotHideContainersAndVMs() async throws {
        let result = try await reader(.services, replacing: #""chargeLevel": 100"#, with: #""chargeLevel": null"#).read()
        XCTAssertNil(result.battery)
        XCTAssertEqual(result.containers.count, 8)
        XCTAssertEqual(result.machines.count, 2)
        XCTAssertEqual(result.linkMbps, 2500)
    }
}
