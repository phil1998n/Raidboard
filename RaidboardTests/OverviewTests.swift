// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
import UIKit
@testable import Raidboard

final class OverviewTests: XCTestCase {
    func testBundledFixture() async throws {
        let value = try await DemoReader().read()
        XCTAssertEqual(value.name, "Demo-Tower")
        XCTAssertEqual(value.capacity, 60_000_000_000_000)
        XCTAssertEqual(value.used, 37_000_000_000_000)
        XCTAssertEqual(value.free, 23_000_000_000_000)
        XCTAssertEqual(value.warnings.map(\.name), ["disk3"])
        XCTAssertEqual(value.warnings.first?.errors, 3)
        XCTAssertEqual(value.disks.filter(\.sleeping).map(\.name), ["disk2", "disk5"])
        XCTAssertNil(value.disks[1].celsius)
        XCTAssertEqual(value.containers.filter(\.running).count, 7)
        XCTAssertEqual(value.containers.filter(\.update).count, 2)
        XCTAssertEqual(value.machines.filter(\.running).count, 1)
    }

    private func altered(_ key: String, _ value: Any) throws -> DemoReader {
        try altered([key: value])
    }

    private func altered(_ values: [String: Any], thirdDiskTemperature: Int? = nil) throws -> DemoReader {
        let original = try DemoReader().bytes(.array)
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
        var data = try XCTUnwrap(root["data"] as? [String: Any])
        var array = try XCTUnwrap(data["array"] as? [String: Any])
        var disks = try XCTUnwrap(array["disks"] as? [[String: Any]])
        for (key, value) in values { disks[0][key] = value }
        if let thirdDiskTemperature { disks[2]["temp"] = thirdDiskTemperature }
        array["disks"] = disks
        data["array"] = array
        root["data"] = data
        return try DemoReader(overrides: [.array: JSONSerialization.data(withJSONObject: root)])
    }

    func testCriticalDiskTakesPriorityOverEarlierReadErrors() async throws {
        let value = try await altered(["numErrors": 1], thirdDiskTemperature: 57).read()
        XCTAssertEqual(value.disks.first?.problem, .readErrors)
        XCTAssertEqual(value.disks[2].problem, .hot)
        XCTAssertEqual(value.warnings.map(\.name), ["disk3", "disk1"])
    }

    func testArraySelectionUsesOnlyCurrentArrayAndPreservesUnknownFill() async throws {
        let tower = try await DemoReader().read()
        let studio = try await DemoReader(profile: .studio).read()
        XCTAssertEqual(tower.selectedDisk(nil)?.name, "disk3")
        XCTAssertEqual(tower.selectedDisk("disk:disk2")?.name, "disk2")
        XCTAssertEqual(tower.selectedDisk("cache:1")?.name, "disk3")
        XCTAssertEqual(studio.selectedDisk("disk:disk3")?.name, "ssd1")
        let unmounted = try await altered("fsSize", 0).read()
        XCTAssertNil(unmounted.selectedDisk("disk:disk1")?.fill)
        let zero = try await altered("fsUsed", 0).read()
        XCTAssertEqual(zero.selectedDisk("disk:disk1")?.fill, 0)
        XCTAssertEqual(tower.selectedDisk("disk:disk1")?.fill, 0.75)
        let missing = try await altered("status", "DISK_NP").read()
        XCTAssertEqual(missing.selectedDisk("disk:disk1")?.name, "disk3")
        let emptyData = String(decoding: try DemoReader().bytes(.array), as: UTF8.self)
            .replacingOccurrences(of: "DISK_OK", with: "DISK_NP")
        let empty = try await DemoReader(overrides: [.array: Data(emptyData.utf8)]).read()
        XCTAssertNil(empty.selectedDisk("disk:disk3"))
        XCTAssertNil(empty.selectedDisk(nil))
    }

    @MainActor func testStorageRevisionInvalidatesChangedDetailsAndShareAccessOnly() async throws {
        let samples = StorageSamples()
        let store = OverviewStore(reader: DemoReader(send: { try await samples.load($0) }))
        await store.reload(for: store.sessionID)
        guard case .ready(let first) = store.phase else { return XCTFail() }
        XCTAssertEqual(first.shares.items?.count, 3)
        let original = store.storageRevision
        await store.reload(for: store.sessionID)
        XCTAssertEqual(store.storageRevision, original)
        await samples.change(.array)
        await store.reload(for: store.sessionID)
        guard case .ready(let changed) = store.phase else { return XCTFail() }
        XCTAssertEqual(changed.selectedDisk("disk:disk1")?.name, "disk3")
        XCTAssertNotEqual(store.storageRevision, original)
        let reduced = store.storageRevision
        await samples.change(.me)
        await store.reload(for: store.sessionID)
        guard case .ready(let limited) = store.phase else { return XCTFail() }
        XCTAssertEqual(limited.shares, .unavailable(.denied))
        XCTAssertNotEqual(store.storageRevision, reduced)
        XCTAssertEqual(limited.disks, changed.disks)
        let denied = store.storageRevision
        let previous = store.sessionID
        store.switchTo(DemoReader(profile: .studio))
        await store.reload(for: store.sessionID)
        XCTAssertNotEqual(store.storageRevision, denied)
        let fresh = store.storageRevision
        await store.reload(for: previous)
        XCTAssertEqual(store.storageRevision, fresh)
    }

    func testBadDataFailsClosed() async throws {
        for reader in try [altered("id", "disk:disk2"), altered("id", " ")] {
            do {
                _ = try await reader.read()
                XCTFail("Accepted invalid disk")
            } catch { XCTAssertEqual(error as? ReadFailure, .invalid) }
        }
    }

    func testImpossibleDiskMeasurementLeavesIdentityAndOtherCountersIntact() async throws {
        for reader in try [altered("fsSize", -1), altered("fsSize", 1), altered("fsUsed", "9223372036854775807")] {
            let overview = try await reader.read()
            let disk = try XCTUnwrap(overview.disks.first)
            XCTAssertEqual(disk.id, "disk:disk1")
            XCTAssertNil(disk.used)
            XCTAssertNil(disk.fill)
        }
    }

    func testUnknownTemperatureStaysMissing() async throws {
        let value = try await altered("temp", NSNull()).read()
        let drive = try XCTUnwrap(value.disks.first)
        XCTAssertFalse(drive.sleeping)
        XCTAssertNil(drive.celsius)
        let asleep = try await altered("isSpinning", false).read()
        XCTAssertNil(asleep.disks.first?.celsius)
        let unmounted = try await altered("fsSize", 0).read()
        XCTAssertNil(unmounted.disks.first?.used)
    }

    func testLanguagesShipWithMatchingKeys() throws {
        func strings(_ language: String) throws -> [String: String] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: "Localizable", ofType: "strings",
                                                     inDirectory: nil, forLocalization: language))
            XCTAssertTrue(path.contains(language + ".lproj"))
            let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: String])
        }
        let reference = try strings("en")
        XCTAssertFalse(reference.isEmpty)
        for language in ["de", "es"] {
            let localized = try strings(language)
            XCTAssertEqual(Set(localized.keys), Set(reference.keys))
            for (key, value) in localized {
                XCTAssertFalse(value.isEmpty)
                XCTAssertEqual(key.components(separatedBy: "%lld").count,
                               value.components(separatedBy: "%lld").count)
            }
        }
    }

    @MainActor func testFailureDiscardsOldDataAndRetryWorks() async {
        let store = OverviewStore()
        await store.reload(for: store.sessionID)
        guard case .ready = store.phase else { return XCTFail() }
        store.simulateFailure()
        XCTAssertEqual(store.phase, .failed(.unavailable))
        await store.reload(for: store.sessionID)
        guard case .ready = store.phase else { return XCTFail() }
    }

    @MainActor func testDecodedErrorIsClassified() async {
        let store = OverviewStore(reader: DemoReader(overrides: [.identity: Data()]))
        await store.reload(for: store.sessionID)
        XCTAssertEqual(store.phase, .failed(.invalid))
    }

    func testBlankDriveNameStillIdentifiesWarningTarget() async throws {
        let value = try await altered("name", "  \n ").read()
        XCTAssertEqual(value.disks.first?.name, "disk:disk1")
    }

    func testServerArtworkAvailableInOfflineBundle() throws {
        for resource in ["hero_welcome", "hero_server", "hero_server_alt"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: resource, ofType: "webp"))
            let image = try XCTUnwrap(UIImage(contentsOfFile: path))
            XCTAssertGreaterThan(image.size.height, image.size.width)
        }
    }

    func testTemperatureWarningsRequireActiveReadingAndProvidedLimits() async throws {
        for (temp, expected) in [(44, false), (45, true), (54, true), (55, true)] {
            let value = try await altered(["temp": temp, "warnTemperatureCelsius": 45,
                                           "criticalTemperatureCelsius": 55]).read()
            XCTAssertEqual(value.disks.first?.warning, expected)
            if temp == 45 { XCTAssertEqual(value.warnings.map(\.name), ["disk3", "disk1"]) }
        }
        let missing = try await altered(["temp": 80, "warnTemperatureCelsius": NSNull(),
                                         "criticalTemperatureCelsius": NSNull()]).read()
        XCTAssertFalse(missing.disks[0].warning)
        let sleeping = try await altered(["temp": 80, "isSpinning": false, "criticalTemperatureCelsius": 55]).read()
        XCTAssertFalse(sleeping.disks[0].warning)
        XCTAssertNil(sleeping.disks[0].celsius)
    }

    func testColorFallbackDoesNotInventAlarmOrSuppressExplicitErrors() async throws {
        let green = try await altered(["status": NSNull(), "color": "GREEN_ON"]).read()
        XCTAssertFalse(green.disks[0].warning)
        let missing = try await altered(["status": "DISK_NP_MISSING", "color": "GREEN_ON"]).read()
        XCTAssertTrue(missing.disks[0].warning)
        let warning = try await altered("color", "YELLOW_ON").read()
        XCTAssertEqual(warning.warnings.map(\.name), ["disk3", "disk1"])
    }

    func testWarningReasonsAndSeverityAtExactLimits() async throws {
        for (temp, expected) in [(45, Overview.Disk.Problem.warm), (55, .hot)] {
            let value = try await altered("temp", temp).read()
            XCTAssertEqual(value.disks[0].problem, expected)
            XCTAssertEqual(value.disks[0].severe, temp == 55)
        }
        let hot = try await altered(["temp": 55, "numErrors": 9]).read()
        XCTAssertEqual(hot.disks[0].problem, .hot)
        XCTAssertEqual(hot.disks[0].errors, 9)
        let failed = try await altered(["temp": 55, "status": "DISK_WRONG"]).read()
        XCTAssertEqual(failed.disks[0].problem, .deviceError)
        let noLimits = try await altered(["temp": 80, "warnTemperatureCelsius": 0, "criticalTemperatureCelsius": -1]).read()
        XCTAssertNil(noLimits.disks[0].problem)
    }
}

private actor StorageSamples {
    private var changed: Set<ReadOperation> = []
    func change(_ operation: ReadOperation) { changed.insert(operation) }

    func load(_ request: SampleRequest) throws -> Data {
        let data = try request.bundled()
        guard changed.contains(request.operation) else { return data }
        let text = String(decoding: data, as: UTF8.self)
        if request.operation == .me {
            return Data(text.replacingOccurrences(of: #""SHARE""#, with: #""NONE""#).utf8)
        }
        let range = try XCTUnwrap(text.range(of: "DISK_OK"))
        return Data(text.replacingCharacters(in: range, with: "DISK_NP").utf8)
    }
}
