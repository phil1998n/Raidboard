// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

@MainActor
final class ServerToolsTests: XCTestCase {
    func testOverviewKeepsTheSavedOrderWhenSectionsAreAdded() throws {
        let saved = try XCTUnwrap(OverviewLayout(rawValue: "usage,-server,status,parity,counts,network,ups,temperatures"))
        XCTAssertEqual(saved.order.prefix(3), [.usage, .server, .status])
        XCTAssertEqual(saved.hidden, [.server])
        XCTAssertEqual(Set(saved.order), Set(OverviewArea.allCases))
        XCTAssertEqual(saved.order.count, OverviewArea.allCases.count)
        XCTAssertEqual(OverviewLayout(rawValue: saved.rawValue), saved)
        for broken in ["", "usage,usage", "usage,unknown"] { XCTAssertNil(OverviewLayout(rawValue: broken), broken) }
    }

    func testFilesAreSortedWithFoldersFirst() {
        let old = Date(timeIntervalSince1970: 100), new = Date(timeIntervalSince1970: 200)
        let rows = [FileRow(name: "b10", kind: .file, size: 5, modified: new), FileRow(name: "b9", kind: .file, size: 9, modified: old),
                    FileRow(name: "z", kind: .folder, modified: old), FileRow(name: "a", kind: .link)]
        XCTAssertEqual(FileOrder.name.sorted(rows).map(\.name), ["z", "a", "b9", "b10"])
        XCTAssertEqual(FileOrder.newest.sorted(rows).map(\.name), ["z", "b10", "b9", "a"])
        XCTAssertEqual(FileOrder.largest.sorted(rows).map(\.name), ["z", "b9", "b10", "a"])
        XCTAssertEqual(FileOrder.name.sorted(rows, query: " B1 ").map(\.name), ["b10"])
    }

    func testFileNamesStayInsideTheFolder() {
        for name in ["a", "Ä b.txt", ".hidden", String(repeating: "x", count: 255)] { XCTAssertTrue(FileRow.validName(name), name) }
        for name in ["", ".", "..", "a/b", "a\nb", "a\u{0}", String(repeating: "ä", count: 128)] { XCTAssertFalse(FileRow.validName(name), name) }
    }

    func testPlansFollowTheClockOfTheServer() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        // Friday, 1 January 2027, 12:00 in Berlin.
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T11:00:00Z"))
        func date(_ text: String) -> Date? { ISO8601DateFormatter().date(from: text) }
        var plan = PlannedAction(target: "plex", minute: 4 * 60 + 30, days: [1, 7])
        XCTAssertEqual(plan.upcoming(after: now, in: zone), date("2027-01-03T03:30:00Z"))
        plan.days = [5]
        plan.minute = 12 * 60 + 1
        XCTAssertEqual(plan.upcoming(after: now, in: zone), date("2027-01-01T11:01:00Z"))
        XCTAssertTrue(plan.possible(now: now, in: zone))

        plan.days = []
        plan.date = PlannedAction.calendar(zone).startOfDay(for: now)
        XCTAssertFalse(plan.possible(now: now, in: zone), "Five minutes are needed")
        plan.minute = 12 * 60 + 5
        XCTAssertTrue(plan.possible(now: now, in: zone))
        plan.action = .reboot
        XCTAssertFalse(plan.possible(now: now, in: zone), "Fifteen minutes are needed")
        plan.minute = 11 * 60
        XCTAssertNil(plan.upcoming(after: now, in: zone))
        XCTAssertFalse(PlannedAction().possible(now: now, in: zone), "A container has to be chosen")
        XCTAssertEqual(PlannedAction().id.count, 16)
    }

    func testHistoryFindsItsSeriesAndIgnoresEmptyOnes() {
        let history = PluginHistory(schema: 1, step: 300, start: 300, series: [
            "cpu": [1], "ram": [nil], "cpuTemp": [40], "temp:disk10": [30], "temp:disk2": [30], "temp:disk3": [nil],
        ])
        XCTAssertEqual(HistoryMeasure.cpu.names(in: history), ["cpu"])
        XCTAssertEqual(HistoryMeasure.memory.names(in: history), [])
        XCTAssertEqual(HistoryMeasure.driveHeat.names(in: history), ["temp:disk2", "temp:disk10"])
        XCTAssertEqual(HistoryMeasure.driveHeat.label("temp:disk2"), "disk2")
    }

    func testNextPlanSkipsWhatDoesNotRun() {
        let soon = Date(timeIntervalSince1970: 100), later = Date(timeIntervalSince1970: 200)
        var page = PluginPage(version: "1", lastRun: soon)
        XCTAssertNil(NextPlanCard.next(page))
        page.plans = [PlannedAction(id: "a", enabled: false, next: soon), PlannedAction(id: "b", skipped: true, next: soon),
                      PlannedAction(id: "c", next: later)]
        XCTAssertEqual(NextPlanCard.next(page)?.id, "c")
    }
}
