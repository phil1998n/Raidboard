// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class StorageRoundingTests: XCTestCase {
    // All values are synthetic. Each drive rounds up one KiB independently.
    private func reader(total: String? = "12000000000", used: String? = "3000000002", free: String? = "9000000000",
                        count: Int = 2, diskUsed: String = "1500000001", diskFree: String = "4500000000",
                        duplicate: Bool = false, trace: ReadingTrace? = nil) throws -> ServerReader {
        let endpoint = try ServerEndpoint("https://lab.invalid")
        var sizes = [String: String]()
        sizes["total"] = total
        sizes["used"] = used
        sizes["free"] = free
        let drives = (0..<count).map { number in
            ["id": duplicate ? "sensitive-private-id" : "test-\(number)", "fsSize": "6000000000", "fsUsed": diskUsed, "fsFree": diskFree]
        }
        let array: [String: Any] = ["state": "STARTED", "capacity": ["kilobytes": sizes],
            "disks": drives, "parities": [], "caches": [], "parityCheckStatus": ["status": "RUNNING"]]
        let payload = try JSONSerialization.data(withJSONObject: ["data": ["array": array]])
        return try ServerReader(endpoint: endpoint, key: Data("synthetic".utf8), trace: trace) { request in
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            if body?["operationName"] as? String == "Array" {
                return ServerReply(url: endpoint.url, status: 200, mime: "application/json", data: payload)
            }
            return try await SimulatorServer.reply(request)
        }
    }

    func testTwoKiBExcessAndOnePerDiskAcrossKeychainRelaunch() async throws {
        for count in [2, 128] {
            let raw = Int64(3_000_000_000 + count)
            let snapshot = try await reader(used: String(raw), count: count).snapshot()
            XCTAssertEqual(snapshot.value.capacity, 12_000_000_000 * 1024)
            XCTAssertEqual(snapshot.value.used, raw * 1024)
            XCTAssertEqual(snapshot.value.free, 9_000_000_000 * 1024)
            XCTAssertEqual(snapshot.value.parityStatus, "RUNNING")
            XCTAssertEqual(snapshot.value.disks.count, count)
            for disk in snapshot.value.disks {
                XCTAssertEqual(disk.used, 1_500_000_001 * 1024)
                XCTAssertEqual(disk.free, 4_500_000_000 * 1024)
                XCTAssertTrue((0...1).contains(try XCTUnwrap(disk.fill)))
            }
            try await reload(snapshot)
        }
    }

    private func reload(_ snapshot: ServerReader.Snapshot) async throws {
        let namespace = UUID()
        let store = DeviceKeychain(profileNamespace: namespace)
        let cert = ServerCertificate(endpoint: snapshot.endpoint, fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"),
                                     expiry: .distantFuture, system: true)
        let profile = try SavedServer(name: "Store", certificate: cert, identity: snapshot.identity)
        try await store.write(profile, key: Data("synthetic".utf8), replacing: nil)
        let target = try ReadingTarget(profile)
        let item = try XCTUnwrap(LastRead(snapshot, for: target, captured: snapshot.captured))
        try await store.keep(item, for: target, valid: { true })
        let fresh = DeviceKeychain(profileNamespace: namespace)
        let loaded = try await fresh.lastRead(target, now: Date())
        XCTAssertEqual(loaded, item)
        XCTAssertEqual(loaded?.used, snapshot.value.used)
        XCTAssertEqual(loaded?.free, snapshot.value.free)
        try await fresh.removeProfile(profile)
    }

    func testKeepTheValidSiblingWithoutComputingOrClampingTheOther() async throws {
        for invalid in ["-1", "12000000001", "9223372036854775807", "NaN"] {
            let a = try await reader(used: invalid, diskFree: invalid).snapshot()
            XCTAssertNil(a.value.used)
            XCTAssertEqual(a.value.free, 9_000_000_000 * 1024)
            XCTAssertNil(a.value.disks.first?.free)
            XCTAssertNotNil(a.value.disks.first?.used)
            try await reload(a)
            let b = try await reader(free: invalid, diskUsed: invalid).snapshot()
            XCTAssertNil(b.value.free)
            XCTAssertEqual(b.value.used, 3_000_000_002 * 1024)
            XCTAssertNil(b.value.disks.first?.fill)
            XCTAssertNotNil(b.value.disks.first?.free)
            try await reload(b)
        }
    }

    func testDecoderTraceNeverIncludesRawKeysOrServerMessages() async throws {
        let endpoint = try ServerEndpoint("https://lab.invalid")
        for (operation, mime, json, expected) in [
            ("Identity", "text/html", "<private>", "IDENTITY http.format"),
            ("Me", "application/json", "{private", "ME json.envelope"),
            ("System", "application/json", #"{"data":{"info":{},"private":"server"}} "#, "SYSTEM metrics"),
            ("Array", "application/json", #"{"data":{"array":{"state":7,"private":"server"}}}"#, "ARRAY state")
        ] {
            let trace = ReadingTrace()
            let reader = try ServerReader(endpoint: endpoint, key: Data("synthetic".utf8), trace: trace) { request in
                let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
                if body?["operationName"] as? String == operation {
                    return ServerReply(url: endpoint.url, status: 200, mime: mime, data: Data(json.utf8))
                }
                return try await SimulatorServer.reply(request)
            }
            do {
                _ = try await reader.snapshot()
                XCTFail("Accepted invalid reply")
            } catch {
                XCTAssertEqual(error as? ReadFailure, .invalid)
                XCTAssertEqual(ConnectionDiagnostic(.read, .invalid, field: trace.field).label, "GRAPHQL-READ " + expected)
            }
        }
    }

    func testMissingCountersAndValidZeroAreDistinctAfterReload() async throws {
        let empty = try await reader(used: "0", free: nil, diskUsed: "0").snapshot()
        XCTAssertEqual(empty.value.used, 0)
        XCTAssertEqual(empty.value.disks.first?.fill, 0)
        XCTAssertNil(empty.value.free)
        try await reload(empty)
        let full = try await reader(used: nil, free: "0").snapshot()
        XCTAssertEqual(full.value.free, 0)
        XCTAssertNil(full.value.used)
        try await reload(full)
    }

    func testStrictFailureIncludesOnlyTheClosedFieldName() async throws {
        let trace = ReadingTrace()
        do {
            _ = try await reader(duplicate: true, trace: trace).snapshot()
            XCTFail("Duplicate drive identifiers must fail")
        } catch {
            XCTAssertEqual(error as? ReadFailure, .invalid)
            XCTAssertEqual(ConnectionDiagnostic(.read, .invalid, field: trace.field).label, "GRAPHQL-READ ARRAY drive.id")
        }
        let good = ReadingTrace()
        _ = try await reader(used: "-1", trace: good).snapshot()
        XCTAssertNil(good.field)
    }

    func testAbsentOrZeroCapacityNeverInventsAReadingAndNoSumCanOverflow() async throws {
        for invalid in [nil, "0", "-1", "9007199254740992"] {
            let snapshot = try await reader(total: invalid, used: "0", free: nil).snapshot()
            XCTAssertNil(snapshot.value.capacity)
            XCTAssertNil(snapshot.value.used)
            XCTAssertNil(snapshot.value.free)
            try await reload(snapshot)
        }
        let max = "9007199254740991"
        let snapshot = try await reader(total: max, used: max, free: max).snapshot()
        XCTAssertEqual(snapshot.value.used, Int64.max - 1023)
        XCTAssertEqual(snapshot.value.free, Int64.max - 1023)
        try await reload(snapshot)
    }
}
#endif
