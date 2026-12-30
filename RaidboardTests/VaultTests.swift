// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if targetEnvironment(simulator)
final class VaultTests: XCTestCase {
    func testMissingAndEmptyAreNotCredentials() async throws {
        let vault = DeviceKeychain()
        let key = SecretKey(profile: UUID(), kind: .api)
        let missing = try await vault.get(key)
        XCTAssertNil(missing)
        do {
            try await vault.put(Data(), for: key)
            try await vault.remove(key)
            XCTFail("Accepted an empty credential")
        } catch { XCTAssertEqual(error as? VaultError, .empty) }
        try await vault.remove(key)
    }

    func testPrivateRecordsStaySeparatedAndAreRemoved() async throws {
        let vault = DeviceKeychain()
        let a = SecretKey(profile: UUID(), kind: .api)
        let b = SecretKey(profile: UUID(), kind: .api)
        let c = SecretKey(profile: a.profile, kind: .ssh)
        addTeardownBlock {
            for key in [a, b, c] { try await vault.remove(key) }
        }
        let first = Data("synthetic-one".utf8)
        let replacement = Data("synthetic-two".utf8)
        try await vault.put(first, for: a)
        try await vault.put(first, for: b)
        try await vault.put(first, for: c)
        try await vault.put(replacement, for: a)
        let updated = try await vault.get(a)
        XCTAssertEqual(updated, replacement)
        try await vault.remove(a)
        let gone = try await vault.get(a)
        let otherProfile = try await vault.get(b)
        let otherKind = try await vault.get(c)
        XCTAssertNil(gone)
        XCTAssertEqual(otherProfile, first)
        XCTAssertEqual(otherKind, first)
    }
}
#endif
