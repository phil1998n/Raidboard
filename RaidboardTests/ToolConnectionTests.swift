// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

@MainActor
final class ToolConnectionTests: XCTestCase {
    func testRealEntryPointsArePresentAndInertUntilOpened() throws {
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://lab.example"),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let server = try SavedServer(name: "Lab", certificate: cert, identity: .init(id: "info:local", hostname: "Fixture"))
        let tools = try XCTUnwrap(ServerToolbox.make(for: ReadingTarget(server)))
        XCTAssertTrue(tools.offersTerminal)
        XCTAssertTrue(tools.offersFiles)
        XCTAssertFalse(tools.offersPower)
        let checks = try XCTUnwrap(ServerToolbox.checks)
        XCTAssertEqual(checks.stage(of: server.id), .off)
        XCTAssertNil(checks.tested)
        let terminal = tools.terminal(.server)
        let files = tools.files()
        XCTAssertEqual(terminal.port, 22)
        XCTAssertNil(files.entries)
        tools.end()
        terminal.connect()
        files.connect()
        XCTAssertEqual(terminal.stage, .ended(noShell: false))
        XCTAssertEqual(files.stage, .ended(noShell: false))
    }
}
