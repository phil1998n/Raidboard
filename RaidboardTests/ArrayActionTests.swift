// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ArrayActionTests: XCTestCase {
    private func target(_ phase: String, state: String = "STARTED", fs: String = "xfs", flags: String = "",
                        date: String = "2026-01-01T10:00:00Z", id: String = "a") throws -> ArrayTarget {
        let json = #"""
        {"array":{"id":"\#(id)","state":"\#(state)","disks":[],"parities":[{"id":"p"}],
        "caches":[{"id":"drive","fsType":"\#(fs)"}],
        "parityCheckStatus":{"status":"\#(phase)","date":"\#(date)"\#(flags)}}}
        """#
        return ArrayTarget(try JSONDecoder().decode(ArrayReply.self, from: Data(json.utf8)).array)
    }

    func testParityActionsDependOnOneUnambiguousRunAndStableTopology() throws {
        for (phase, commands) in [("NEVER_RUN", [ArrayAction.stop, .check, .correct]),
                                  ("COMPLETED", [.stop, .check, .correct]), ("CANCELLED", [.stop, .check, .correct]),
                                  ("RUNNING", [.stop, .pause, .cancel]), ("PAUSED", [.stop, .resume, .cancel]), ("UNKNOWN", [])] {
            let item = try target(phase)
            XCTAssertEqual(ArrayAction.allCases.filter(item.permits), commands)
        }
        let current = try target("RUNNING")
        XCTAssertNotEqual(current, try target("RUNNING", date: "2026-03-20T10:00:00Z"))
        XCTAssertNotEqual(current, try target("RUNNING", fs: "luks:xfs"))
        XCTAssertFalse(try target("RUNNING", flags: #","paused":true"#).permits(.pause))
        XCTAssertFalse(try target("COMPLETED", flags: #","running":true"#).permits(.correct))
        XCTAssertFalse(try target("COMPLETED", id: "").permits(.stop))
        XCTAssertFalse(try target("PAUSED", state: "STOPPED").permits(.start))
    }

    func testInvalidSuppliedDateCannotIdentifyAnActiveRun() throws {
        let first = try target("RUNNING", date: "2026-01-01T10:00:00.000000001Z")
        XCTAssertNotEqual(first, try target("RUNNING", date: "2026-01-01T10:00:00.000000002Z"))
        XCTAssertEqual(first, try target("RUNNING", date: "2026-01-01T11:00:00.000000001+01:00"))
        let json = #"{"array":{"id":"a","state":"STARTED","disks":[],"parities":[{"id":"p"}],"caches":[],"parityCheckStatus":{"status":"RUNNING","date":false}}}"#
        let invalid = try JSONDecoder().decode(ArrayReply.self, from: Data(json.utf8))
        XCTAssertFalse(ArrayTarget(invalid.array).permits(.cancel))
        for date in ["not-a-timestamp", "2999-01-01T10:00:00Z"] {
            let item = try target("RUNNING", date: date)
            XCTAssertFalse(item.permits(.pause))
            XCTAssertFalse(item.permits(.cancel))
            XCTAssertFalse(item.permits(.stop))
        }
    }

    func testEncryptedStartSendsOnlySeparatePrintableVariableOnHTTPS() throws {
        let protected = try target("COMPLETED", state: "STOPPED", fs: "LuKs:zfs")
        let plain = try target("COMPLETED", state: "STOPPED")
        XCTAssertTrue(protected.encrypted)
        XCTAssertFalse(plain.encrypted)
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        let action = ServerAction.array(.start, protected)
        XCTAssertTrue(action.needsConfirmation)
        let pass = "fixture 123$"
        for invalid in ["pass\n", "a\u{0}b", "café"] {
            XCTAssertThrowsError(try action.request(for: endpoint, key: "synthetic", password: invalid))
        }
        XCTAssertThrowsError(try action.request(for: LANAddress("http://192.168.10.12").endpoint, key: "synthetic", password: pass))
        XCTAssertThrowsError(try ServerAction.array(.start, plain).request(for: endpoint, key: "synthetic", password: pass))
        for value in ["", pass] {
            let request = try action.request(for: endpoint, key: "synthetic", password: value)
            let fields = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            XCTAssertEqual(fields?["operationName"] as? String, value.isEmpty ? "SetArrayState" : "StartEncryptedArray")
            let text = try XCTUnwrap(fields?["query"] as? String)
            XCTAssertFalse(text.contains(pass))
            XCTAssertEqual(text.contains("decryptionPassword"), !value.isEmpty)
            XCTAssertEqual(fields?["variables"] as? [String: String], value.isEmpty ? ["state":"START"] : ["password":pass])
        }
    }

    func testParityCorrectionIsExplicitAndAFalseOrUnknownResponseIsNeverConfirmed() throws {
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        for (kind, phase) in [(ArrayAction.check, "COMPLETED"), (.correct,"COMPLETED"), (.pause,"RUNNING"),
                              (.resume,"PAUSED"), (.cancel,"RUNNING")] {
            let action = ServerAction.array(kind, try target(phase))
            XCTAssertEqual(action.needsConfirmation, kind != .pause && kind != .resume)
            let request = try action.request(for: endpoint, key: "synthetic")
            let fields = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            XCTAssertEqual(fields?["variables"] as? [String: Bool],
                           kind == .check || kind == .correct ? ["correct":kind == .correct] : [:])
            for flag in ["true", "false", "null", "1", "{}", #"{"error":"failed"}"#] {
                let raw = Data(#"{"data":{"parityCheck":{"\#(kind.resultField)":\#(flag)}}}"#.utf8)
                let reply = ServerReply(url: endpoint.url, status: 200, mime: "application/json", data: raw)
                if flag == "true" { try action.validate(reply, endpoint: endpoint) }
                else { XCTAssertThrowsError(try action.validate(reply, endpoint: endpoint)) }
            }
        }
    }
}
