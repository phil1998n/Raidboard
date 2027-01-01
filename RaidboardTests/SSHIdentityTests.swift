// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class SSHIdentityTests: XCTestCase {
    func testPublicLineAndSignatureFollowTheSSHFormat() throws {
        let identity = try SSHIdentity.create()
        let parts = identity.line.split(separator: " ")
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0], "ecdsa-sha2-nistp256")
        let blob = try XCTUnwrap(Data(base64Encoded: String(parts[1])))
        XCTAssertEqual(blob.count, 4 + 19 + 4 + 8 + 4 + 65)
        XCTAssertEqual(try SSHKey(blob).algorithm, "ecdsa-sha2-nistp256")
        // A high first bit needs a zero in front, leading zeros go.
        let raw = Data([0xFF]) + Data(repeating: 1, count: 31) + Data([0, 0, 0x7F]) + Data(repeating: 2, count: 29)
        XCTAssertEqual(SSHIdentity.wire(raw),
                       Data([0, 0, 0, 33, 0, 0xFF]) + Data(repeating: 1, count: 31) + Data([0, 0, 0, 30, 0x7F]) + Data(repeating: 2, count: 29))
        XCTAssertEqual(try JSONDecoder().decode(SSHIdentity.self, from: JSONEncoder().encode(identity)), identity)
    }

    /// Only together with a local test service, see Scripts/ssh-key-loopback.py.
    @MainActor func testRealServiceAcceptsOnlyTheInstalledKey() async throws {
        let setup = ProcessInfo.processInfo.environment
        guard let port = setup["RB_SSH_PORT"].flatMap(Int.init), let user = setup["RB_SSH_USER"], let file = setup["RB_SSH_KEYS"] else {
            throw XCTSkip("No local SSH service")
        }
        let identity = try SSHIdentity.create(), stranger = try SSHIdentity.create()
        try Data((identity.line + "\n").utf8).write(to: URL(fileURLWithPath: file))
        // Different random signatures also cover short and long numbers.
        for _ in 0..<12 {
            let reply = try await SSHSession.fixtureKeyLogin(port: port, user: user, identity: identity)
            XCTAssertEqual(reply, SSHKeyOrder.done + "\n")
        }
        do {
            _ = try await SSHSession.fixtureKeyLogin(port: port, user: user, identity: stranger)
            XCTFail("A foreign key was accepted")
        } catch { XCTAssertEqual(error as? SSHFailure, .rejected) }
    }

    func testOnlyTheOwnLineReachesACommand() throws {
        let line = try SSHIdentity.create().line
        for order in [SSHKeyOrder.install(line), .remove(line)] {
            XCTAssertTrue(try order.command().contains("f='/boot/config/ssh/root/authorized_keys'"))
        }
        for wrong in ["", line + "'; reboot; '", line + "\nssh-rsa AAAA", "ssh-rsa " + line, line.replacing("raidboard-ios-", with: "$(x)")] {
            XCTAssertThrowsError(try SSHKeyOrder.install(wrong).command())
            XCTAssertThrowsError(try SSHKeyOrder.remove(wrong).command())
        }
    }
}
