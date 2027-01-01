// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class DriveReportTests: XCTestCase {
    func testParitySpeedFormatsAndImpossibleNumbers() {
        for (text, expected) in [("138.9 MB/s", 138_900_000), ("150000000", 150_000_000),
                                 ("1.5 GB/s", 1_500_000_000), ("128 KB/s", 128_000), ("100", 100_000_000)] {
            XCTAssertEqual(ParityRun.speed(text), Int64(expected))
        }
        for text in ["Unavailable", "0", "-1", "1.3.2", "1e9", "NaN", "1 TB/s", " \n", String(repeating: "9", count: 40)] {
            XCTAssertNil(ParityRun.speed(text))
        }
    }

    func testImpossibleFutureOrIncompleteRunCannotTurnIntoAValidEmptyHistory() throws {
        for row in [
            #"{"date":"2099-12-01T10:00:00Z","status":"COMPLETED"}"#,
            #"{"date":null,"errors":-1,"status":"FAILED"}"#,
            #"{"date":"2026-03-01T12:00:00Z","duration":-10,"status":"FAILED"}"#
        ] {
            let raw = #"{"extensions":{"fixtureProfile":"tower"},"data":{"parityHistory":[\#(row)]}}"#
            XCTAssertThrowsError(try DemoReader(overrides: [.parityHistory: Data(raw.utf8)]).parityRuns())
        }
    }

    func testHistoryRejectsPartialOrForeignResponses() throws {
        for json in [
            #"{"errors":[{"message":"PRIVATE"}],"data":{"parityHistory":[]}}"#,
            #"{"extensions":{"fixtureProfile":"studio"},"data":{"parityHistory":[]}}"#,
            #"{"errors":[{"message":"history file not found","extensions":{"code":"FORBIDDEN"}}]}"#
        ] {
            XCTAssertThrowsError(try DemoReader(overrides: [.parityHistory: Data(json.utf8)]).parityRuns()) {
                XCTAssertFalse(String(describing: $0).contains("PRIVATE"))
            }
        }
        let empty = #"{"errors":[{"message":"Parity history file not found: /fake","extensions":{"code":"INTERNAL_SERVER_ERROR"}}],"extensions":{"fixtureProfile":"tower"}}"#
        XCTAssertTrue(try DemoReader(overrides: [.parityHistory: Data(empty.utf8)]).parityRuns().isEmpty)
        let runs = try DemoReader().parityRuns()
        XCTAssertEqual(runs.count, 4)
        XCTAssertEqual(runs.map(\.status), ["COMPLETED", "COMPLETED", "CANCELLED", "COMPLETED"])
    }

    func testBlankHistoryRowAndMissingMeasurementsDoNotImplySuccess() throws {
        let local = """
        {"extensions":{"fixtureProfile":"tower"},"data":{"parityHistory":[
        {"date":"2026-09-11T12:15:00.000Z","duration":0,"speed":"Unavailable","status":"CANCELLED","errors":2},
        {"date":null,"duration":0,"status":"COMPLETED","errors":0}]}}
        """
        let data = try DemoReader(overrides: [.parityHistory: Data(local.utf8)]).parityRuns()
        XCTAssertEqual(data.count, 1)
        XCTAssertNil(data.first?.bytesPerSecond)
        XCTAssertNil(data.first?.duration)
        XCTAssertEqual(data.first?.errors, 2)
        XCTAssertEqual(data.first?.status, "CANCELLED")
    }

    private func reader(_ mutate: (inout [String: Any]) -> Void) throws -> DemoReader {
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: DemoReader().bytes(.pluginStatus)) as? [String: Any])
        let data = try XCTUnwrap(root["data"] as? [String: [String: String]])
        let line = try XCTUnwrap(data["logFile"]?["content"])
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        mutate(&fields)
        let text = String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
        root["data"] = ["logFile": ["content": text]]
        return DemoReader(overrides: [.pluginStatus: try JSONSerialization.data(withJSONObject: root)])
    }

    func testNoSMARTFromMissingFeatureWrongDriveOrAmbiguousReports() async throws {
        let overview = try await DemoReader().read()
        let disk = try XCTUnwrap(overview.disks.first { $0.name == "disk2" })
        let disabled = try reader { $0["features"] = ["smart": ["state": "off"]] }
        XCTAssertThrowsError(try disabled.smart(for: disk))
        XCTAssertThrowsError(try DemoReader(profile: .studio).smart(for: disk))
        let duplicate = try reader { entry in
            let rows = entry["smart"] as? [[String: Any]] ?? []
            entry["smart"] = rows + rows
        }
        XCTAssertThrowsError(try duplicate.smart(for: disk))
        let future = try reader { entry in
            entry["smart"] = [["name": "disk2", "time": DemoReader.referenceTime + 1, "health": "ok", "asleep": true]]
        }
        XCTAssertThrowsError(try future.smart(for: disk))
        XCTAssertEqual(try future.plugin().fans.count, 3)
    }

    func testSleepingSMARTShowsSavedValuesAndPreservesLargeRawText() async throws {
        let overview = try await DemoReader().read()
        let saved = try DemoReader().smart(for: overview.disks[1])
        XCTAssertTrue(saved.asleep)
        XCTAssertLessThan(saved.time, DemoReader.referenceTime)
        let hot = try DemoReader().smart(for: overview.disks[2])
        XCTAssertTrue(hot.rows.contains { $0.raw == "9007199254740993" })
        XCTAssertTrue(hot.rows.contains { $0.level == .warning })
        let pool = try DemoReader().smart(for: overview.pools[0])
        XCTAssertFalse(pool.rows.isEmpty)
    }

    func testSmartStatusAndMalformedInput() throws {
        let report = try reader { entry in
            entry["smart"] = [["name": "disk3", "time": DemoReader.referenceTime, "asleep": false, "health": "failed",
                "attributes": [["id": 5, "name": "reallocated", "raw": "0000"],
                               ["id": 197, "name": "pending", "raw": "0002 (old)"],
                               ["id": 1, "name": "test", "raw": "0", "failed": "now"]]]]
        }.plugin()
        let disk = try XCTUnwrap(report.smart.first)
        XCTAssertEqual(disk.rows.map(\.level), [.normal, .warning, .critical])
        let bad = try reader { $0["smart"] = "PRIVATE" }.plugin()
        XCTAssertTrue(bad.smart.isEmpty)
        XCTAssertFalse(bad.fans.isEmpty)
    }

    func testPluginNVMeTextHexAndOneTerabyteAreIsolatedFromATA() throws {
        let report = try reader { entry in
            var drives = entry["smart"] as? [[String: Any]] ?? []
            drives.append(["name": "nvme1", "time": DemoReader.referenceTime, "asleep": false,
                           "nvme": ["criticalWarning": "0x04", "percentageUsed": "100",
                                    "dataUnitsRead": "1953125", "availableSpare": "1",
                                    "availableSpareThreshold": "10", "powerCycles": "invalid",
                                    "futureField": ["ignored"]] as [String: Any]])
            entry["smart"] = drives
        }.plugin()
        XCTAssertTrue(report.smart.contains { $0.name == "disk2" })
        let rows = try XCTUnwrap(report.smart.first { $0.name == "nvme1" }?.rows)
        XCTAssertEqual(rows.filter { $0.level == .critical }.count, 2)
        XCTAssertTrue(rows.contains { $0.level == .warning })
        XCTAssertTrue(rows.contains { $0.raw == "1.0 TB" })
    }

    func testInvalidDeviceAndOtherPluginFieldsCannotEraseValidSamples() throws {
        let result = try reader { entry in
            var samples = entry["smart"] as? [[String: Any]] ?? []
            samples.append(["name": "bad", "time": [], "asleep": false])
            entry["smart"] = samples
            entry["gpu"] = "PRIVATE"
            entry["fans"] = [["name": "ok", "rpm": 600], ["name": "missing"]]
        }.plugin()
        XCTAssertTrue(result.smart.contains { $0.name == "disk2" })
        XCTAssertEqual(result.fans.map(\.name), ["ok"])
        XCTAssertTrue(result.gpus.isEmpty)
    }

    func testSMARTTimestampCannotPostdateSourceSnapshot() throws {
        let report = try reader { entry in
            entry["time"] = DemoReader.referenceTime - 300
            entry["smart"] = [["name": "disk2", "time": DemoReader.referenceTime,
                               "health": "ok", "asleep": true]]
        }.plugin()
        XCTAssertTrue(report.smart.isEmpty)
    }

    func testSuspendedZFSWithNoSizesStillShowsStateAndSMART() throws {
        let report = try reader { entry in
            entry["zfs"] = ["pools": [["name": "offline", "state": "SUSPENDED",
                                         "size": NSNull(), "used": NSNull()] as [String: Any]]]
        }.plugin()
        XCTAssertEqual(report.pools.first?.state, "SUSPENDED")
        XCTAssertNil(report.pools.first?.size)
        XCTAssertFalse(report.smart.isEmpty)
    }
}
