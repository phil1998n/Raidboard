// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

@MainActor
final class ForegroundTests: XCTestCase {
    func testQueuedReadCannotStartAfterProfileChange() async {
        let store = OverviewStore()
        let id = store.sessionID
        let delayed = Task { await store.reload(for: id) }
        store.switchTo(DemoReader(profile: .studio))
        await delayed.value
        XCTAssertEqual(store.phase, .loading)
        XCTAssertNil(store.lastConfirmed)
    }

    func testClockRollbackAndAgeBoundaryHideOldResultsBeforeRefresh() async throws {
        for age in [-1.0, 0, 64.999, 65, 3600] {
            let store = OverviewStore()
            await store.reload(for: store.sessionID)
            let success = try XCTUnwrap(store.lastConfirmed)
            let previous = store.phase
            store.suspend()
            store.resume(at: success.addingTimeInterval(age))
            XCTAssertEqual(store.phase, age < 0 || age >= 65 ? .loading : previous)
            XCTAssertEqual(store.lastConfirmed, success)
        }
    }

    func testInactiveStateRejectsReadsAndIgnoresQueuedRequestsAfterResume() async {
        let store = OverviewStore()
        let id = store.sessionID
        store.suspend()
        await store.reload(for: store.sessionID)
        XCTAssertEqual(store.phase, .loading)
        store.resume(at: Date())
        await store.reload(for: id)
        XCTAssertEqual(store.phase, .loading)
        await store.reload(for: store.sessionID)
        guard case .ready = store.phase else { return XCTFail() }
    }

    func testFailureCannotAdvanceTimestampOrLeakItToNextSession() async throws {
        let store = OverviewStore()
        await store.reload(for: store.sessionID)
        let first = try XCTUnwrap(store.lastConfirmed)
        store.simulateFailure()
        XCTAssertEqual(store.lastConfirmed, first)
        store.switchTo(DemoReader(profile: .studio))
        XCTAssertNil(store.lastConfirmed)
        await store.reload(for: store.sessionID)
        store.close()
        XCTAssertNil(store.lastConfirmed)
    }

    func testDowngradedInfoStopsCountingAsWarning() async {
        let fault = InboxFault()
        let store = OverviewStore(reader: DemoReader(send: { try await fault.receive($0) }))
        await store.reload(for: store.sessionID)
        await store.simulateWarning(for: store.sessionID)
        XCTAssertEqual(store.newAlertIDs, ["sample"])
        await fault.downgrade()
        await store.reload(for: store.sessionID)
        XCTAssertTrue(store.newAlertIDs.isEmpty)
    }

    func testTemporaryInboxFailureRestoresUnopenedBadgeOnly() async {
        let fault = InboxFault()
        let store = OverviewStore(reader: DemoReader(send: { try await fault.receive($0) }))
        await store.reload(for: store.sessionID)
        await store.simulateWarning(for: store.sessionID)
        XCTAssertEqual(store.newAlertIDs, ["sample"])
        await fault.setBroken(true)
        await store.reload(for: store.sessionID)
        XCTAssertTrue(store.newAlertIDs.isEmpty)
        await fault.setBroken(false)
        await store.reload(for: store.sessionID)
        XCTAssertEqual(store.newAlertIDs, ["sample"])
        store.openedAlerts(store.inboxPresentation)
        await store.reload(for: store.sessionID)
        XCTAssertTrue(store.newAlertIDs.isEmpty)
    }
    func testInactiveDashboardRejectsCommandsAndHidesPendingWarnings() async {
        let store = OverviewStore()
        await store.reload(for: store.sessionID)
        XCTAssertTrue(store.canSimulateWarning)
        store.suspend()
        XCTAssertFalse(store.canSimulateWarning)
        store.resume(at: Date())
        await store.simulateWarning(for: store.sessionID)
        XCTAssertEqual(store.newAlertIDs, ["sample"])
        let before = store.phase
        store.suspend()
        XCTAssertTrue(store.newAlertIDs.isEmpty)
        store.openedAlerts(store.inboxPresentation)
        store.simulateFailure()
        XCTAssertEqual(store.phase, before)
        store.resume(at: Date())
        XCTAssertEqual(store.newAlertIDs, ["sample"])
    }

    func testStaleMenuCannotSwitchDuringSuspensionOrAfterClose() async {
        let store = OverviewStore()
        await store.reload(for: store.sessionID)
        store.suspend()
        let session = store.sessionID
        store.switchTo(DemoReader(profile: .studio))
        XCTAssertEqual(session, store.sessionID)
        store.resume(at: Date())
        await store.reload(for: store.sessionID)
        guard case .ready(let value) = store.phase else { return XCTFail() }
        XCTAssertEqual(value.name, "Demo-Tower")
        store.close()
        let final = store.sessionID
        store.switchTo(DemoReader(profile: .studio))
        store.simulateFailure()
        XCTAssertEqual(store.sessionID, final)
        XCTAssertEqual(store.phase, .loading)
    }

    func testLateInboxPresentationCannotAcknowledgeAnotherSession() async {
        let store = OverviewStore()
        await store.reload(for: store.sessionID)
        await store.simulateWarning(for: store.sessionID)
        let original = store.inboxPresentation
        let delayedOpen = { store.openedAlerts(original) }
        store.switchTo(DemoReader(profile: .studio))
        store.switchTo(DemoReader(profile: .tower))
        await store.reload(for: store.sessionID)
        await store.simulateWarning(for: store.sessionID)
        XCTAssertEqual(store.newAlertIDs, ["sample"])
        delayedOpen()
        XCTAssertEqual(store.newAlertIDs, ["sample"])
    }

    func testUnavailableInboxCannotConsumePendingWarning() async {
        let fault = InboxFault()
        let store = OverviewStore(reader: DemoReader(send: { try await fault.receive($0) }))
        await store.reload(for: store.sessionID)
        let earlier = store.inboxPresentation
        await store.simulateWarning(for: store.sessionID)
        store.openedAlerts(earlier)
        XCTAssertEqual(store.newAlertIDs, ["sample"])
        let pending = store.inboxPresentation
        await fault.setBroken(true)
        await store.reload(for: store.sessionID)
        store.openedAlerts(pending)
        await fault.setBroken(false)
        await store.reload(for: store.sessionID)
        XCTAssertEqual(store.newAlertIDs, ["sample"])
    }

    func testUnavailableDashboardCannotOfferAnInbox() async {
        let store = OverviewStore()
        XCTAssertNil(store.inboxPresentation)
        await store.reload(for: store.sessionID)
        XCTAssertNotNil(store.inboxPresentation)
        store.suspend()
        XCTAssertNil(store.inboxPresentation)
        store.resume(at: Date())
        store.simulateFailure()
        XCTAssertNil(store.inboxPresentation)
        await store.reload(for: store.sessionID)
        store.lockDemo(for: store.sessionID)
        XCTAssertNil(store.inboxPresentation)
        store.close()
        XCTAssertNil(store.inboxPresentation)
    }

    func testPreviousInboxCannotClearTheSameIDAfterAnAccessGap() async {
        let fault = InboxFault()
        let store = OverviewStore(reader: DemoReader(send: { try await fault.receive($0) }))
        await store.reload(for: store.sessionID)
        await store.simulateWarning(for: store.sessionID)
        let old = store.inboxPresentation
        await fault.setBroken(true)
        await store.reload(for: store.sessionID)
        await fault.setBroken(false)
        await store.reload(for: store.sessionID)
        store.openedAlerts(old)
        XCTAssertEqual(store.newAlertIDs, ["sample"])
        store.openedAlerts(store.inboxPresentation)
        XCTAssertTrue(store.newAlertIDs.isEmpty)
    }

    func testPracticeRequiresBothServiceSectionsAndActiveProfile() async throws {
        let store = OverviewStore()
        XCTAssertFalse(store.canPractice)
        await store.reload(for: store.sessionID)
        XCTAssertTrue(store.canPractice)
        store.suspend()
        XCTAssertFalse(store.canPractice)
        store.resume(at: Date())
        let source = String(decoding: try DemoReader().bytes(.me), as: UTF8.self)
        for grant in ["DOCKER", "VMS"] {
            let restricted = source.replacingOccurrences(of: grant, with: "UNRELATED")
            store.switchTo(DemoReader(overrides: [.me: Data(restricted.utf8)]))
            await store.reload(for: store.sessionID)
            XCTAssertFalse(store.canPractice)
        }
        store.switchTo(DemoReader(profile: .studio))
        await store.reload(for: store.sessionID)
        XCTAssertFalse(store.canPractice)
    }

}

private actor InboxFault {
    var broken = false
    var downgraded = false
    func downgrade() { downgraded = true }
    func setBroken(_ value: Bool) { broken = value }
    func receive(_ request: SampleRequest) throws -> Data {
        if broken && request.operation == .unread { throw ReadFailure.unavailable }
        let bytes = try request.bundled()
        if downgraded && request.operation == .unread {
            return Data(String(decoding: bytes, as: UTF8.self)
                .replacingOccurrences(of: "n2", with: "sample").utf8)
        }
        return bytes
    }
}
