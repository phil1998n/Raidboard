// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ServerValueTests: XCTestCase {
    func testMissingTargetPortDoesNotInventAMapping() async throws {
        for token in ["null", "-1", "65536", "0"] {
            let data = String(decoding: try DemoReader().bytes(.services), as: UTF8.self)
                .replacingOccurrences(of: #""privatePort": 2283"#, with: #""privatePort": "# + token)
            let value = try await DemoReader(overrides: [.services: Data(data.utf8)]).read()
            let immich = try XCTUnwrap(value.containers.first { $0.id == "docker:immich" })
            XCTAssertEqual(immich.ports, ["2283 → ?/tcp"])
        }
    }

    func testFractionalCapacityKeepsWholeBytesWithoutFloatingPointRounding() async throws {
        let data = String(decoding: try DemoReader().bytes(.array), as: UTF8.self)
            .replacingOccurrences(of: "58593750000", with: "8796093022208.0009765625")
            .replacingOccurrences(of: "22460937500", with: "22460937500.5")
        let value = try await DemoReader(overrides: [.array: Data(data.utf8)]).read()
        XCTAssertEqual(value.capacity, 9_007_199_254_740_993)
        XCTAssertEqual(value.free, 23_000_000_000_512)
    }

    func testInvalidCapacityAndOverflowFailClosed() throws {
        for token in ["", " ", "12.", ".5", "1.5.2", "1e9", "+1", "-0.5", "0,25", "NaN",
                      "9007199254740992", "9007199254740992.1", "0." + String(repeating: "5", count: 1000)] {
            let data = String(decoding: try DemoReader().bytes(.array), as: UTF8.self)
                .replacingOccurrences(of: "58593750000", with: token)
            let reader = DemoReader(overrides: [.array: Data(data.utf8)])
            XCTAssertThrowsError(try JSONDecoder().decode(CapacityKiB.self, from: JSONEncoder().encode(token)))
            let reply: ArrayReply = try reader.response(.array)
            XCTAssertNil(reply.array.capacity?.kilobytes?.total, token)
        }
    }
}
