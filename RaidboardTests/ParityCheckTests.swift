// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ParityCheckTests: XCTestCase {
    private func sample(_ status: String, _ details: [String: Any] = [:], state: String = "STARTED") throws -> DemoReader {
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: DemoReader().bytes(.array)) as? [String: Any])
        var array = try XCTUnwrap((root["data"] as? [String: Any])?["array"] as? [String: Any])
        var check = details
        check["status"] = status
        array["parityCheckStatus"] = check
        array["state"] = state
        root["data"] = ["array": array]
        return DemoReader(overrides: [.array: try JSONSerialization.data(withJSONObject: root)])
    }

    func testReadSelectionIncludesProgressSpeedModeAndTimeWithoutActions() throws {
        let request = try ServerQuery.array.request(for: ServerEndpoint("https://parity.invalid"), key: "synthetic")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let query = try XCTUnwrap(root["query"] as? String)
        let fields = try XCTUnwrap(query.components(separatedBy: "parityCheckStatus").last?.split(separator: "}").first)
        XCTAssertEqual(Set(fields.split(whereSeparator: { $0.isWhitespace || $0 == "{" }).map(String.init)),
                       ["status", "errors", "date", "speed", "progress", "correcting", "paused", "running"])
        XCTAssertTrue(query.contains("query Array"))
        XCTAssertFalse(query.contains("mutation"))
    }

    func testOnlyApplicableFieldsChangeAReading() async throws {
        let running = try await sample("RUNNING").read()
        let paused = try await sample("PAUSED").read()
        let completed = try await sample("COMPLETED").read()
        for fields in [["speed": "138.9"], ["progress": 0], ["progress": 100], ["correcting": false]] as [[String: Any]] {
            let actual = try await sample("RUNNING", fields).read()
            XCTAssertNotEqual(actual, running)
            let done = try await sample("COMPLETED", fields).read()
            XCTAssertEqual(done, completed)
        }
        let stoppedSpeed = try await sample("PAUSED", ["speed": "138.9"]).read()
        XCTAssertEqual(stoppedSpeed, paused)
        let partial = try await sample("PAUSED", ["progress": 74]).read()
        XCTAssertNotEqual(partial, paused)
        let dated = try await sample("COMPLETED", ["date": "2026-03-05T10:20:30.123+01:00"]).read()
        XCTAssertNotEqual(dated, completed)
    }

    func testMissingWrongAndOutOfRangeMeasurementsCannotManufactureProgress() async throws {
        let running = try await sample("RUNNING").read()
        for progress: Any in [-1, 101, 2.5, "23", NSNull(), true, Int.max] {
            let result = try await sample("RUNNING", ["progress": progress, "correcting": "true"]).read()
            XCTAssertEqual(result, running)
        }
        for speed: Any in ["0", "nan", "-1", "1.2.3", "115 MB/s MB/s", "PRIVATE", "1e90", 9, NSNull()] {
            let result = try await sample("RUNNING", ["speed": speed]).read()
            XCTAssertEqual(result, running)
        }
        let completed = try await sample("COMPLETED").read()
        for date: Any in ["2026-02-31T12:00:00Z", "2026-01-01", "2026-01-01T10:00:00",
                          "2026-01-01T10:00:00Z trailing", "2099-12-01T00:00:00Z", 9, NSNull()] {
            let result = try await sample("COMPLETED", ["date": date]).read()
            XCTAssertEqual(result, completed)
        }
    }

    func testExplicitByteUnitMustNotBeScaledLikeUnitlessMegabytes() {
        XCTAssertEqual(ParityRun.speed("987 B/s"), 987)
        XCTAssertEqual(ParityRun.speed("987"), 987_000_000)
        XCTAssertNil(ParityRun.speed("1\nMB/s"))
    }

    func testOmitPreviousProgressAndDateForStoppedAndUnknownChecks() async throws {
        let details: [String: Any] = ["progress": 63, "speed": "132 MB/s", "date": "2026-03-05T09:20:30Z",
                                      "correcting": true, "errors": 3]
        let stopped = try await sample("RUNNING", details, state: "STOPPED").read()
        let unknown = try await sample("PRIVATE", details).read()
        let never = try await sample("NEVER_RUN", details).read()
        for value in [stopped, unknown, never] {
            XCTAssertNil(value.parity.progress)
            XCTAssertNil(value.parity.bytesPerSecond)
            XCTAssertNil(value.parity.correcting)
            XCTAssertNil(value.parity.date)
        }
        XCTAssertEqual(stopped.parityStatus, "UNKNOWN")
        XCTAssertEqual(unknown.parityStatus, "UNKNOWN")
        XCTAssertEqual(never.parityStatus, "NEVER_RUN")
        for status in ["FAILED", "CANCELLED", "COMPLETED"] {
            let value = try await sample(status, details).read()
            XCTAssertNil(value.parity.progress)
            XCTAssertNil(value.parity.bytesPerSecond)
            XCTAssertNil(value.parity.correcting)
            XCTAssertEqual(value.parity.date, try Date("2026-03-05T09:20:30Z", strategy: .iso8601))
            XCTAssertEqual(value.parityErrors, 3)
        }
    }

    func testActiveModeAndReplacedFieldsStayIndependent() async throws {
        let value = try await sample("RUNNING", ["speed": "147.1", "progress": 78, "correcting": true,
                                                "date": "2026-03-05T09:20:30Z"]).read()
        XCTAssertEqual(value.parity.progress, 78)
        XCTAssertEqual(value.parity.bytesPerSecond, 147_100_000)
        XCTAssertEqual(value.parity.correcting, true)
        XCTAssertNil(value.parity.date)
        let reduced = try await sample("PAUSED", ["speed": "147.1", "progress": -1, "correcting": false]).read()
        XCTAssertNil(reduced.parity.progress)
        XCTAssertNil(reduced.parity.bytesPerSecond)
        XCTAssertEqual(reduced.parity.correcting, false)
        let dated = try await sample("COMPLETED", ["date": "2026-03-05T10:20:30.123+01:00"]).read()
        XCTAssertEqual(try XCTUnwrap(dated.parity.date).timeIntervalSince1970,
                       try Date("2026-03-05T09:20:30Z", strategy: .iso8601).timeIntervalSince1970 + 0.123,
                       accuracy: 0.00001)
    }

    #if DEBUG && targetEnvironment(simulator)
    func testCachedArrayCannotSurviveDeniedReadOrCancellation() async throws {
        let target = try ServerEndpoint("https://parity.invalid")
        let first = ServerBatch(now: .zero)
        let reader = try ServerReader(endpoint: target, key: Data("synthetic".utf8), batch: first, send: SimulatorServer.reply)
        let initial = try await reader.read()
        XCTAssertEqual(initial.parity.progress, 37)
        for mode in ["deny", "cancel", "permission", "missing"] {
            let next = ServerBatch(previous: first.plan, now: .seconds(12), area: .storage)
            let update = try ServerReader(endpoint: target, key: Data("synthetic".utf8), batch: next) { request in
                let payload = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
                let op = payload?["operationName"] as? String
                let reply = try await SimulatorServer.reply(request)
                if mode == "permission", op == "Me" {
                    let denied = #"{"data":{"me":{"roles":["VIEWER"],"permissions":[]}}}"#
                    return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(denied.utf8))
                }
                if op == "Array" {
                    if mode == "cancel" { throw CancellationError() }
                    if mode == "missing" { throw ReadFailure.unavailable }
                    throw ReadFailure.denied
                }
                return reply
            }
            do {
                let value = try await update.read()
                XCTAssertEqual(mode, "missing")
                XCTAssertTrue(next.plan.stale)
                XCTAssertNil(value.parity.progress)
                XCTAssertNil(value.parity.bytesPerSecond)
                XCTAssertEqual(value.disks, initial.disks)
            } catch {
                if mode == "cancel" { XCTAssertTrue(error is CancellationError) }
                else { XCTAssertNotEqual(mode, "missing"); XCTAssertEqual(error as? ReadFailure, .denied) }
            }
        }
    }
    #endif
}
