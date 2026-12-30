// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class PluginSnapshotTests: XCTestCase {
    private let installed = Data(#"{"data":{"installedUnraidPlugins":["raidboard.plg"]}}"#.utf8)
    private let line = #"""
    {"schema":1,"interval":300,"time":1000,"features":{"history":{"state":"ok"},"smart":{"state":"off"},"updates":{"state":"blocked"},"fans":{"state":"ok"},"gpu":false,"push":{"state":"ok"},"schedule":{"state":"ok"},"future":[]},"extra":42}
    """#

    private func log(_ content: String, errors: Bool = false) throws -> Data {
        var response: [String: Any] = ["data": ["logFile": ["content": content]]]
        if errors { response["errors"] = [["message": "synthetic"]] }
        return try JSONSerialization.data(withJSONObject: response)
    }

    func testPluginDetection() {
        let other = Data(#"{"data":{"installedUnraidPlugins":["not-raidboard.plg"]}}"#.utf8)
        XCTAssertEqual(PluginSnapshot.parse(plugins: other, status: nil, now: 1000), .absent)
        XCTAssertEqual(PluginSnapshot.parse(plugins: installed, status: nil, now: 1000), .invalid)
    }

    func testOnlyRecognizedReadFeaturesAndFreshStatus() throws {
        let status = try log(line)
        XCTAssertEqual(PluginSnapshot.parse(plugins: installed, status: status, now: 1900),
                       .current([.history, .fans]))
        XCTAssertEqual(PluginSnapshot.parse(plugins: installed, status: status, now: 1901), .stale)
        XCTAssertEqual(PluginSnapshot.parse(plugins: installed, status: status, now: 999), .invalid)
    }

    func testFutureSchemaAndPartialErrors() throws {
        let future = try log(#"{"schema":2}"#)
        XCTAssertEqual(PluginSnapshot.parse(plugins: installed, status: future, now: 1000), .needsUpdate)
        let partial = try log(line, errors: true)
        XCTAssertEqual(PluginSnapshot.parse(plugins: installed, status: partial, now: 1000), .invalid)
        let damaged = try log(line.replacingOccurrences(of: "300", with: "0"))
        XCTAssertEqual(PluginSnapshot.parse(plugins: installed, status: damaged, now: 1000), .invalid)
    }
}
