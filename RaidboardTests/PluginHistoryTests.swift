// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class PluginHistoryTests: XCTestCase {
    let now: Int64 = 1_798_621_200

    private func sample(_ days: Int = 28, _ value: (Double) -> Double?) -> PluginHistory {
        let count = days * 8
        let values = (0..<count).map { value(Double($0) / 8) }
        return PluginHistory(schema: 1, step: 10_800, start: now - Int64(count - 1) * 10_800,
                             series: ["use:array": values])
    }

    func testOneOffCopyCleanupAndOldHistoryAreNotForecasts() {
        let once = sample { $0 < 20 ? 78 : 90 }
        let cleanup = sample { $0 < 18 ? 75 + $0 : 85 - ($0 - 18) / 2 }
        let rising = sample { 82 + $0 * 0.25 }
        XCTAssertNil(once.daysUntilFull(now: now))
        XCTAssertNil(cleanup.daysUntilFull(now: now))
        XCTAssertNil(rising.daysUntilFull(now: now + 5 * 86_400))
        XCTAssertNil(sample(5) { 85 + $0 }.daysUntilFull(now: now))
        XCTAssertNil(sample { _ in nil }.daysUntilFull(now: now))
        XCTAssertNil(sample { 20 + $0 / 2 }.daysUntilFull(now: now))
    }

    func testGrowthWithGapsAndFullArray() throws {
        let growth = sample { 82 + $0 * 0.25 }
        XCTAssertEqual(try XCTUnwrap(growth.daysUntilFull(now: now)), 44, accuracy: 3)
        let gaps = sample { Int($0) % 3 == 0 ? nil : 82 + $0 * 0.25 }
        XCTAssertNotNil(gaps.daysUntilFull(now: now))
        let full = sample { min(100, 90 + $0 * 0.5) }
        XCTAssertEqual(try XCTUnwrap(full.daysUntilFull(now: now)), 0, accuracy: 1)
    }

    func testInvalidTimelineAndNonFiniteSamples() {
        for step in [Int64(0), -1, 86_401, Int64.max] {
            let history = PluginHistory(schema: 1, step: step, start: 5, series: ["cpu": [5, 6]])
            XCTAssertFalse(history.valid(at: now))
        }
        let future = PluginHistory(schema: 1, step: 300, start: now, series: ["cpu": [12, 14]])
        XCTAssertFalse(future.valid(at: now))
        let broken = sample { _ in .infinity }
        XCTAssertFalse(broken.valid(at: now))
        let oversize = sample(126) { _ in 1 }
        XCTAssertFalse(oversize.valid(at: now))
    }

    func testClosedPluginGatesAndGapPreservation() throws {
        XCTAssertThrowsError(try DemoReader(profile: .studio).plugin()) {
            XCTAssertEqual($0 as? ReadFailure, .denied)
        }
        let broken = DemoReader(overrides: [.history: Data()])
        let summary = try broken.plugin()
        XCTAssertNil(summary.history)
        XCTAssertEqual(summary.fans.count, 3)
        let report = try DemoReader().plugin()
        let history = try XCTUnwrap(report.history)
        XCTAssertEqual(history.series["temp:disk3"]?.count, 448)
        XCTAssertTrue(history.series["temp:disk3"]?.contains(nil) == true)
        XCTAssertEqual(try XCTUnwrap(history.daysUntilFull(now: report.now)), 77, accuracy: 1)
        XCTAssertEqual(report.pools.first?.used, 1_640_000_000_000)
    }

    func testStalePluginOrNewSchemaCannotDisplayHardware() throws {
        let source = String(decoding: try DemoReader().bytes(.pluginStatus), as: UTF8.self)
        for replacement in ["0", "9999999999"] {
            let bad = source.replacingOccurrences(of: String(DemoReader.referenceTime), with: replacement)
            XCTAssertNotEqual(bad, source)
            XCTAssertThrowsError(try DemoReader(overrides: [.pluginStatus: Data(bad.utf8)]).plugin())
        }
        let newer = source.replacingOccurrences(of: #"\"schema\":1"#, with: #"\"schema\":2"#)
        XCTAssertNotEqual(newer, source)
        XCTAssertThrowsError(try DemoReader(overrides: [.pluginStatus: Data(newer.utf8)]).plugin()) {
            XCTAssertEqual($0 as? ReadFailure, .unsupported)
        }
        let partial = Data(#"{"errors":[{"message":"PRIVATE"}]}"#.utf8)
        XCTAssertThrowsError(try DemoReader(overrides: [.pluginStatus: partial]).plugin())
    }

    func testWrongIntervalOrStaleHistoryIsNotAnEightWeekReport() throws {
        let original = String(decoding: try DemoReader().bytes(.history), as: UTF8.self)
        for (old, new) in [(#"\"step\":10800"#, #"\"step\":300"#), ("1793793600", "1693793600")] {
            let changed = original.replacingOccurrences(of: old, with: new)
            XCTAssertNotEqual(changed, original)
            let report = try DemoReader(overrides: [.history: Data(changed.utf8)]).plugin()
            XCTAssertTrue(report.history == nil)
            XCTAssertEqual(report.fans.count, 3)
        }
    }

    func testDemoPeriodsValidateEverySeriesAndFailIndependently() throws {
        let reader = DemoReader()
        let report = try reader.plugin()
        for (period, step, count) in [(HistoryPeriod.day, 300, 288), (.week, 1800, 336), (.weeks, 10800, 448)] {
            let history = try XCTUnwrap(report.histories[period])
            XCTAssertEqual(history.step, Int64(step))
            XCTAssertEqual(history.series.count, 9)
            XCTAssertTrue(history.series.values.allSatisfy { $0.count == count })
            XCTAssertTrue(history.series["temp:disk3"]?.contains(nil) == true)
            let json = String(decoding: try reader.bytes(period.operation), as: UTF8.self)
            for changed in [json.replacingOccurrences(of: "tower", with: "studio"),
                            json.replacingOccurrences(of: #"\"ram\":["#, with: #"\"ram\":[0,"#),
                            json.replacingOccurrences(of: #"\"gpuLoad:0\":["#, with: #"\"gpuLoad:0\":[101,"#)] {
                XCTAssertNotEqual(json, changed)
                let partial = try DemoReader(overrides: [period.operation: Data(changed.utf8)]).plugin()
                XCTAssertTrue(partial.histories[period] == nil)
                XCTAssertEqual(partial.histories.count, 2)
                XCTAssertEqual(partial.history == nil, period == .weeks)
            }
        }
        let swapped = try DemoReader(overrides: [.historyDay: reader.bytes(.historyWeek),
                                                  .historyWeek: reader.bytes(.historyDay)]).plugin()
        XCTAssertEqual(Set(swapped.histories.keys), [.weeks])
    }
}
