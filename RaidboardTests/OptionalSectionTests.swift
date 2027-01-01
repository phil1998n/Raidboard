// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class OptionalSectionTests: XCTestCase {
    func testMissingRightsAreNotEmptyLists() async throws {
        let data = try await DemoReader(profile: .studio).read()
        XCTAssertEqual(data.shares, .unavailable(.denied))
        XCTAssertEqual(data.unread, .unavailable(.denied))
        XCTAssertEqual(data.archived, .unavailable(.denied))
        XCTAssertTrue(data.pools.isEmpty)
    }

    func testIncompleteSectionsLeaveOtherResultsVisible() async throws {
        let partial = Data(#"{"errors":[{"message":"PRIVATE"}],"data":{"shares":[]}}"#.utf8)
        let data = try await DemoReader(overrides: [.shares: partial, .unread: partial]).read()
        XCTAssertEqual(data.shares, .unavailable(.partial))
        XCTAssertEqual(data.unread, .unavailable(.partial))
        XCTAssertEqual(data.archived.items?.map(\.id), ["n3"])
        XCTAssertEqual(data.disks.count, 5)
    }

    func testWrongInboxAndDuplicateIDsAreRejected() async throws {
        let demo = DemoReader()
        let inbox = try demo.bytes(.unread)
        let duplicate = String(decoding: inbox, as: UTF8.self).replacingOccurrences(of: "n2", with: "n1")
        let data = try await DemoReader(overrides: [.archive: inbox, .unread: Data(duplicate.utf8)]).read()
        XCTAssertEqual(data.archived, .unavailable(.invalid))
        XCTAssertEqual(data.unread, .unavailable(.invalid))
    }

    func testShareOverflowIsLocal() async throws {
        let invalid = Data(#"{"extensions":{"fixtureProfile":"tower"},"data":{"shares":[{"id":"s","name":"media","used":"9223372036854775807"}]}}"#.utf8)
        let data = try await DemoReader(overrides: [.shares: invalid]).read()
        XCTAssertEqual(data.shares, .unavailable(.invalid))
        XCTAssertEqual(data.unread.items?.count, 2)
    }

    func testSizesAndParityAreSeparate() async throws {
        let data = try await DemoReader().read()
        XCTAssertEqual(data.pools.first?.used, 1_640_000_000_000)
        XCTAssertNil(data.parities.first?.used)
        XCTAssertEqual(data.parityStatus, "COMPLETED")
        XCTAssertEqual(data.capacity, 60_000_000_000_000)
        let media = try XCTUnwrap(data.shares.items?.first { $0.name == "media" })
        XCTAssertEqual(media.used, 14_000_000_000_000)
        XCTAssertEqual(media.free, 8_000_000_000_000)
    }
}
