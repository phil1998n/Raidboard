// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

@MainActor
final class DemoLockTests: XCTestCase {
    let now = ContinuousClock.now

    private func armed() async throws -> OverviewStore {
        let store = OverviewStore()
        await store.reload(for: store.sessionID)
        store.lockDemo(for: store.sessionID)
        let token = try XCTUnwrap(store.requestUnlock(for: store.sessionID, at: now))
        store.finishUnlock(token, result: .approved, at: now)
        await store.reload(for: store.sessionID)
        guard case .ready = store.phase else { throw ReadFailure.invalid }
        return store
    }

    func testTimeoutBoundaryUsesMonotonicBackgroundTimeOnly() async throws {
        for (elapsed, locked) in [(Duration.seconds(10), false), (.seconds(30), false),
                                  (.milliseconds(30_001), true), (.seconds(60), true), (.seconds(-1), true)] {
            let store = try await armed()
            let success = try XCTUnwrap(store.lastConfirmed)
            store.suspend()
            store.enterBackground(at: now)
            store.resume(at: success, instant: now.advanced(by: elapsed))
            XCTAssertEqual(store.demoLock.locked, locked)
            if locked {
                XCTAssertEqual(store.phase, .loading)
                XCTAssertNil(store.lastConfirmed)
                XCTAssertNil(store.sampleScope)
            } else {
                XCTAssertNotNil(store.sampleScope)
            }
        }
        let inactive = try await armed()
        inactive.suspend()
        inactive.resume(at: Date(), instant: now.advanced(by: .seconds(600)))
        XCTAssertFalse(inactive.demoLock.locked)
    }

    func testPickerExceptionOnlyAppliesToOneTripAndNeverToBrowser() async throws {
        for (reason, seconds, locked) in [(DemoLock.Break.documentPicker, 60, false),
                                         (.documentPicker, 300, false), (.documentPicker, 301, true),
                                         (.browser, 60, true), (.ordinary, 60, true)] {
            let store = try await armed()
            store.enterBackground(at: now, reason: reason)
            let resumed = now.advanced(by: .seconds(seconds))
            store.resume(at: Date(), instant: resumed)
            XCTAssertEqual(store.demoLock.locked, locked)
            store.enterBackground(at: resumed)
            store.resume(at: Date(), instant: resumed.advanced(by: .seconds(60)))
            XCTAssertTrue(store.demoLock.locked)
        }
    }

    func testRepeatedBackgroundCannotPostponeOrUpgradeOrdinaryBreak() async throws {
        let store = try await armed()
        store.enterBackground(at: now)
        store.enterBackground(at: now.advanced(by: .seconds(29)), reason: .documentPicker)
        store.resume(at: Date(), instant: now.advanced(by: .seconds(31)))
        XCTAssertTrue(store.demoLock.locked)
        store.resume(at: Date(), instant: now)
        XCTAssertTrue(store.demoLock.locked)
    }

    func testOnlyCurrentSuccessfulAnswerCanResumeAndReload() async throws {
        let store = OverviewStore()
        let old = store.sessionID
        store.lockDemo(for: old)
        let locked = store.sessionID
        XCTAssertNotEqual(old, locked)
        XCTAssertNil(store.requestUnlock(for: old))
        for result in [DemoLock.Result.denied, .canceled, .unavailable] {
            let id = try XCTUnwrap(store.requestUnlock(for: locked))
            XCTAssertNil(store.requestUnlock(for: locked))
            store.finishUnlock(id, result: result)
            XCTAssertEqual(store.demoLock.feedback, result)
            store.finishUnlock(id, result: .approved)
            XCTAssertTrue(store.demoLock.locked)
        }
        let id = try XCTUnwrap(store.requestUnlock(for: locked))
        store.finishUnlock(UUID(), result: .approved)
        XCTAssertTrue(store.demoLock.locked)
        store.finishUnlock(id, result: .approved)
        XCTAssertFalse(store.demoLock.locked)
        XCTAssertNotEqual(locked, store.sessionID)
        await store.reload(for: old)
        await store.reload(for: locked)
        XCTAssertEqual(store.phase, .loading)
        await store.reload(for: store.sessionID)
        XCTAssertNotNil(store.sampleScope)
    }

    func testOldApprovalCannotUnlockAfterSuspensionClosureOrTimeout() async throws {
        let store = OverviewStore()
        store.lockDemo(for: store.sessionID)
        let id = try XCTUnwrap(store.requestUnlock(for: store.sessionID))
        store.suspend()
        XCTAssertNil(store.demoLock.attempt)
        XCTAssertNil(store.requestUnlock(for: store.sessionID))
        store.finishUnlock(id, result: .approved)
        store.resume(at: Date())
        store.finishUnlock(id, result: .approved)
        XCTAssertTrue(store.demoLock.locked)
        for seconds in [-1, 31] {
            let late = try XCTUnwrap(store.requestUnlock(for: store.sessionID, at: now))
            store.finishUnlock(late, result: .approved, at: now.advanced(by: .seconds(seconds)))
            XCTAssertTrue(store.demoLock.locked)
            XCTAssertEqual(store.demoLock.feedback, .expired)
        }
        let last = try XCTUnwrap(store.requestUnlock(for: store.sessionID))
        store.close()
        store.finishUnlock(last, result: .approved)
        XCTAssertNil(store.requestUnlock(for: store.sessionID))
        XCTAssertNil(store.demoLock.attempt)
        await store.reload(for: store.sessionID)
        XCTAssertEqual(store.phase, .loading)
    }

    func testProfileChangeRelocksAndLockedCommandsCannotRevealEitherProfile() async throws {
        let store = try await armed()
        let tower = store.sessionID
        store.switchTo(DemoReader(profile: .studio))
        XCTAssertTrue(store.demoLock.locked)
        let studio = store.sessionID
        XCTAssertNil(store.requestUnlock(for: tower))
        store.switchTo(DemoReader())
        store.simulateFailure()
        await store.simulateWarning(for: studio)
        await store.reload(for: studio)
        XCTAssertEqual(studio, store.sessionID)
        XCTAssertEqual(store.phase, .loading)
        XCTAssertNil(store.sampleScope)
        XCTAssertFalse(store.canSimulateWarning)
        let approval = try XCTUnwrap(store.requestUnlock(for: studio))
        store.finishUnlock(approval, result: .approved)
        store.lockDemo(for: tower)
        XCTAssertFalse(store.demoLock.locked)
        await store.reload(for: store.sessionID)
        guard case .ready(let value) = store.phase else { return XCTFail() }
        XCTAssertEqual(value.name, "Demo-Studio")
        XCTAssertNil(store.sampleScope)
    }

    func testUnarmedDemoKeepsOrdinaryResumeBehavior() async {
        let store = OverviewStore()
        store.enterBackground(at: now)
        store.resume(at: Date(), instant: now.advanced(by: .seconds(600)))
        XCTAssertFalse(store.demoLock.locked)
        XCTAssertNil(store.requestUnlock(for: store.sessionID))
        await store.reload(for: store.sessionID)
        XCTAssertNotNil(store.sampleScope)
    }

    func testMissingResponseDoesNotPreventRetryAndLateTimerCannotEndNewRequest() throws {
        let store = OverviewStore()
        store.lockDemo(for: store.sessionID)
        let session = store.sessionID
        let first = try XCTUnwrap(store.requestUnlock(for: session, at: now))
        XCTAssertNil(store.requestUnlock(for: session, at: now.advanced(by: .seconds(29))))
        let later = now.advanced(by: .seconds(30))
        let second = try XCTUnwrap(store.requestUnlock(for: session, at: later))
        XCTAssertNotEqual(first, second)
        store.finishUnlock(first, result: .approved, at: later)
        store.finishUnlock(first, result: .expired, at: later)
        XCTAssertTrue(store.demoLock.locked)
        XCTAssertEqual(store.demoLock.attempt?.id, second)
        store.finishUnlock(second, result: .approved, at: later)
        XCTAssertFalse(store.demoLock.locked)
    }

    func testApprovalAtRequestDeadlineFailsEvenIfTimerHasNotRun() throws {
        let store = OverviewStore()
        store.lockDemo(for: store.sessionID)
        let id = try XCTUnwrap(store.requestUnlock(for: store.sessionID, at: now))
        store.finishUnlock(id, result: .approved, at: now.advanced(by: .seconds(30)))
        XCTAssertTrue(store.demoLock.locked)
        XCTAssertEqual(store.demoLock.feedback, .expired)
    }
}
