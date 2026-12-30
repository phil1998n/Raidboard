// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ValueTests: XCTestCase {
    func testInvalidIntegersAndConversionOverflow() throws {
        for token in ["-1", "1.5", "true", #""1e5""#, #""42 GB""#, #""-1""#, #""9223372036854775808""#] {
            XCTAssertThrowsError(try JSONDecoder().decode(ByteCount.self, from: Data(token.utf8)))
        }
        let max = try JSONDecoder().decode(ByteCount.self, from: Data("9223372036854775807".utf8))
        XCTAssertThrowsError(try max.fromKiB())
    }

    func testBigIntPrecisionAndUnits() throws {
        for token in ["9007199254740993", #""9007199254740993""#] {
            let number = try JSONDecoder().decode(ByteCount.self, from: Data(token.utf8))
            XCTAssertEqual(number.value, 9_007_199_254_740_993)
        }
        let size = try JSONDecoder().decode(ByteCount.self, from: Data("123".utf8))
        XCTAssertEqual(try size.fromKiB(), 125_952)
    }

    func testVersionGateRejectsMalformedAndPrerelease() {
        for text in ["4.37.5", "4.37.6-beta", "4.37", "4.37.6x", "4..37.6", "", "v4.37.06"] {
            XCTAssertFalse(ServerVersion.allowsTemperatures(text))
        }
        XCTAssertFalse(ServerVersion.allowsTemperatures(nil))
        for text in ["4.37.6", "v4.37.16+build.8", "4.100.0"] {
            XCTAssertTrue(ServerVersion.allowsTemperatures(text))
        }
    }

    func testNoTemperatureReadOnUnknownAPI() async throws {
        let reader = DemoReader(overrides: [.temperatures: Data("not readable".utf8)])
        var overrides = reader.overrides
        for op in [ReadOperation.identity, .system] {
            let json = String(decoding: try reader.bytes(op), as: UTF8.self)
            overrides[op] = Data(json.replacingOccurrences(of: "4.37.16", with: "unknown").utf8)
        }
        let view = try await DemoReader(overrides: overrides).read()
        XCTAssertNil(view.cpuCelsius)
    }
}
