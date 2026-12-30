// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ResponseLimitTests: XCTestCase {
    func testPaddedCoreResponseIsRejectedBeforeDecoding() async throws {
        let oversized = try DemoReader().bytes(.array) + Data(repeating: 32, count: 1_048_576)
        do {
            _ = try await DemoReader(overrides: [.array: oversized]).read()
            XCTFail("Accepted an oversized core reply")
        } catch { XCTAssertEqual(error as? ReadFailure, .invalid) }
    }

    func testPaddedOptionalResponseDoesNotHideWarnings() async throws {
        let oversized = try DemoReader().bytes(.unread) + Data(repeating: 32, count: 1_048_576)
        let overview = try await DemoReader(overrides: [.unread: oversized]).read()
        XCTAssertEqual(overview.unread, .unavailable(.invalid))
        XCTAssertEqual(overview.warnings.map(\.name), ["disk3"])
    }
}
