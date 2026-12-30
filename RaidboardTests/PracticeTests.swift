// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class PracticeTests: XCTestCase {
    func testRestrictedProfileCannotBeginOrConfirm() throws {
        var practice = Practice()
        XCTAssertNil(practice.begin(.container, profile: .studio))
        let pending = try XCTUnwrap(practice.begin(.container, profile: .tower))
        XCTAssertFalse(practice.confirm(pending, profile: .studio))
        XCTAssertFalse(practice.confirm(pending, profile: .tower))
        XCTAssertTrue(practice.isRunning(.container))
    }

    func testCancellationAndNewTargetInvalidateOldConfirmation() throws {
        var practice = Practice()
        let old = try XCTUnwrap(practice.begin(.container, profile: .tower))
        practice.cancel()
        XCTAssertFalse(practice.confirm(old, profile: .tower))
        let first = try XCTUnwrap(practice.begin(.container, profile: .tower))
        _ = practice.begin(.vm, profile: .tower)
        XCTAssertFalse(practice.confirm(first, profile: .tower))
        XCTAssertTrue(practice.isRunning(.container))
        XCTAssertFalse(practice.isRunning(.vm))
    }

    func testSingleUseAndResetCannotModifyTheDashboard() async throws {
        let baseline = try await DemoReader().read()
        var practice = Practice()
        for target in Practice.Target.allCases {
            let before = practice.isRunning(target)
            let pending = try XCTUnwrap(practice.begin(target, profile: .tower))
            XCTAssertTrue(practice.confirm(pending, profile: .tower))
            XCTAssertFalse(practice.confirm(pending, profile: .tower))
            XCTAssertEqual(practice.isRunning(target), !before)
        }
        let old = try XCTUnwrap(practice.begin(.vm, profile: .tower))
        practice = Practice()
        XCTAssertFalse(practice.confirm(old, profile: .tower))
        let after = try await DemoReader().read()
        XCTAssertEqual(baseline, after)
        XCTAssertTrue(practice.isRunning(.container))
        XCTAssertFalse(practice.isRunning(.vm))
    }
}
