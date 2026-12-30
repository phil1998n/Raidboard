// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ConsistencyTests: XCTestCase {
    private func corrupt(_ operation: ReadOperation, _ original: String, _ replacement: String) throws -> DemoReader {
        let bytes = try DemoReader().bytes(operation)
        let json = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(json.contains(original))
        return DemoReader(overrides: [operation: Data(json.replacingOccurrences(of: original, with: replacement).utf8)])
    }

    func testInvalidDockerIDsLeaveVMsAndWarningsVisible() async throws {
        for id in ["docker:adguard-home", "", "  "] {
            let value = try await corrupt(.services, "docker:home-assistant", id).read()
            XCTAssertFalse(value.dockerAvailable)
            XCTAssertTrue(value.containers.isEmpty)
            XCTAssertEqual(value.machines.count, 2)
            XCTAssertEqual(value.warnings.map(\.name), ["disk3"])
        }
    }

    func testDuplicateVMIDsAreLocalToVMs() async throws {
        let value = try await corrupt(.services, "vm:1", "vm:0").read()
        XCTAssertFalse(value.vmsAvailable)
        XCTAssertTrue(value.machines.isEmpty)
        XCTAssertEqual(value.containers.count, 8)
    }

    func testFixtureMixIsRejectedEvenWhenIdentityMatches() async throws {
        for op in [ReadOperation.me, .array] {
            let other = try DemoReader().bytes(op)
            do {
                _ = try await DemoReader(profile: .studio, overrides: [op: other]).read()
                XCTFail("Accepted foreign \(op)")
            } catch { XCTAssertEqual(error as? ReadFailure, .identity) }
        }
    }

    func testConflictingArchiveDoesNotHideTheWarning() async throws {
        let value = try await corrupt(.archive, "n3", "n1").read()
        XCTAssertEqual(value.unread.items?.first?.id, "n1")
        XCTAssertEqual(value.archived, .unavailable(.invalid))
    }

    func testBlankShareTitleFallsBackToStableID() async throws {
        let value = try await corrupt(.shares, "media", "  ").read()
        XCTAssertEqual(value.shares.items?.first { $0.id == "s3" }?.name, "s3")
    }

    func testBlankServiceLabelsUseStableIDs() async throws {
        let machines = try await corrupt(.services, "Windows 11", "   ").read()
        XCTAssertEqual(machines.machines.last?.name, "vm:1")
        let containers = try await corrupt(.services, "/adguard-home", "/  ").read()
        XCTAssertEqual(containers.containers.first?.name, "docker:adguard-home")
    }

    func testIndependentServiceGrantsHideOnlyTheDeniedArea() async throws {
        let withoutVMs = try await corrupt(.me, "VMS", "UNRELATED").read()
        XCTAssertFalse(withoutVMs.canReadVMs)
        XCTAssertFalse(withoutVMs.vmsAvailable)
        XCTAssertTrue(withoutVMs.machines.isEmpty)
        XCTAssertTrue(withoutVMs.dockerAvailable)
        let withoutDocker = try await corrupt(.me, "DOCKER", "UNRELATED").read()
        XCTAssertFalse(withoutDocker.canReadContainers)
        XCTAssertFalse(withoutDocker.dockerAvailable)
        XCTAssertTrue(withoutDocker.containers.isEmpty)
        XCTAssertTrue(withoutDocker.vmsAvailable)
    }
}
