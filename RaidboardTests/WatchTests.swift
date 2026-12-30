// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class WatchTests: XCTestCase {
    private func notice(_ id: String, _ seconds: Int?, level: String = "WARNING") -> Notice {
        Notice(id: id, title: "Title", subject: "Subject", description: "Not retained",
               importance: level, type: "UNREAD", timestamp: seconds.map { time($0).ISO8601Format() })
    }

    private func time(_ seconds: Int) -> Date { Date(timeIntervalSince1970: Double(seconds)) }

    func testFastServerNeverSuppressesNextWarning() {
        var watch = AlertCursor()
        let future = notice("future", 100_000)
        XCTAssertEqual(watch.accept([future], now: time(10_000)), [])
        XCTAssertEqual(watch.since, time(10_000))
        let list = [future, notice("next", 10_001, level: "ALERT")]
        XCTAssertEqual(watch.accept(list, now: time(10_002)), ["next"])
        XCTAssertEqual(watch.accept(list, now: time(10_003)), [])
    }

    func testDeviceClockMovesBackAndNoTimestampIsRemembered() {
        var watch = AlertCursor()
        XCTAssertTrue(watch.accept([notice("first", 10_000)], now: time(10_000)).isEmpty)
        let next = [notice("new", 9_000), notice("undated", nil)]
        XCTAssertEqual(watch.accept(next, now: time(9_000)), ["new", "undated"])
        XCTAssertEqual(watch.since, time(9_000))
        XCTAssertTrue(watch.accept([], now: time(9_001)).isEmpty)
        XCTAssertTrue(watch.accept(next, now: time(9_002)).isEmpty)
    }

    func testOldRestoredOrInfoOnlyDoesNotBecomeNew() {
        var watch = AlertCursor()
        XCTAssertTrue(watch.accept([notice("first", 80)], now: time(90)).isEmpty)
        XCTAssertTrue(watch.accept([notice("older", 79), notice("text", 95, level: "INFO")],
                                   now: time(99)).isEmpty)
        XCTAssertEqual(watch.accept([notice("sameSecond", 80)], now: time(100)), ["sameSecond"])
    }

    func testHundredsOfUnreadItemsAreNotReplayed() {
        var watch = AlertCursor()
        let many = (0..<350).map { notice("id-\($0)", nil) }
        XCTAssertTrue(watch.accept(many, now: time(1)).isEmpty)
        XCTAssertTrue(watch.accept(many, now: time(2)).isEmpty)
        XCTAssertEqual(watch.seen.count, 350)
        XCTAssertTrue(watch.accept([], now: time(3)).isEmpty)
        XCTAssertEqual(watch.seen.count, 300)
    }
}
