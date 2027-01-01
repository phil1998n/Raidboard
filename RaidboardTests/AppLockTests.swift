// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

@MainActor
final class AppLockTests: XCTestCase {
    func testLocksAtLaunchAndAfterTheGraceOnly() async {
        let start = ContinuousClock.now
        var answer = AppLock.Answer.refused
        let lock = AppLock(enabled: true) { answer }
        XCTAssertTrue(lock.locked)
        await lock.unlock()
        XCTAssertTrue(lock.locked)
        answer = .confirmed
        await lock.unlock()
        XCTAssertFalse(lock.locked)

        lock.left(at: start)
        lock.returned(enabled: true, at: start + .seconds(30))
        XCTAssertFalse(lock.locked)
        lock.left(at: start)
        lock.left(at: start + .seconds(25))
        lock.returned(enabled: true, at: start + .seconds(31))
        XCTAssertTrue(lock.locked)
    }

    func testStaysOpenWhenTurnedOffOrWithoutAPasscode() async {
        let start = ContinuousClock.now
        let open = AppLock(enabled: false) { .refused }
        open.left(at: start)
        open.returned(enabled: false, at: start + .seconds(900))
        XCTAssertFalse(open.locked)
        let unprotected = AppLock(enabled: true) { .unavailable }
        await unprotected.unlock()
        XCTAssertFalse(unprotected.locked)
    }
}
