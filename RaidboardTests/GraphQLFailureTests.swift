// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class GraphQLFailureTests: XCTestCase {
    private func reject(_ op: ReadOperation, _ text: String, _ failure: ReadFailure,
                        file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await DemoReader(overrides: [op: Data(text.utf8)]).read()
            XCTFail("Accepted invalid \(op)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ReadFailure, failure, file: file, line: line)
            XCTAssertFalse(String(describing: error).contains("PRIVATE"), file: file, line: line)
        }
    }

    func testPartialResponseNeverDisplaysItsDataOrMessage() async {
        for operation in [ReadOperation.identity, .me, .system, .array] {
            await reject(operation, #"{"extensions":{"fixtureProfile":"tower"},"data":{},"errors":[{"message":"PRIVATE"}]}"#, .partial)
        }
    }

    func testAccessErrorsAndMissingPermissionsFailClosed() async {
        await reject(.me, #"{"errors":[{"message":"PRIVATE","extensions":{"code":"FORBIDDEN"}}]}"#, .denied)
        await reject(.me, #"{"extensions":{"fixtureProfile":"tower"},"data":{"me":{"roles":["VIEWER"],"permissions":[]}}}"#, .denied)
        await reject(.me, #"{"extensions":{"fixtureProfile":"tower"},"data":{"me":{"roles":["ADMIN"],"permissions":[]}}}"#, .denied)
        await reject(.me, #"{"extensions":{"fixtureProfile":"tower"},"data":{"me":{"roles":["VIEWER"],"permissions":[{"resource":"ARRAY","actions":["UPDATE_ANY"]}]}}}"#, .denied)
    }

    func testIdentityVersionAndMalformedData() async {
        await reject(.identity, #"{"extensions":{"fixtureProfile":"tower"},"data":{"info":{"os":{"hostname":"Other"},"versions":{"core":{"unraid":"7.4.1","api":"4.37.16"}}}}}"#, .identity)
        await reject(.identity, #"{"extensions":{"fixtureProfile":"tower"},"data":{"info":{"os":{"hostname":"Demo-Tower"},"versions":{"core":{"unraid":"7.1.9","api":"4.37.16"}}}}}"#, .unsupported)
        await reject(.array, #"{"extensions":{"fixtureProfile":"tower"},"data":null}"#, .invalid)
        await reject(.system, "PRIVATE", .invalid)
    }
}
