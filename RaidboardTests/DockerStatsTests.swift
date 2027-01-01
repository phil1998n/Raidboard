// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class DockerStatsTests: XCTestCase {
    func testSortOnceWhenTheVisibleRunningSetHasAllSamples() {
        let a = Overview.Service(id: "1", name: "Alpha", state: .running, update: false)
        let b = Overview.Service(id: "2", name: "Beta", state: .running, update: false)
        let c = Overview.Service(id: "3", name: "Gamma", state: .paused, update: false)
        var order = ContainerOrder()
        order.record([a, b, c], readings: ["2": 14])
        XCTAssertEqual(order.ids, ["1", "2", "3"])
        order.record([a, b, c], readings: ["1": 1, "2": 14])
        XCTAssertEqual(order.ids, ["2", "1", "3"])
        order.record([a, b, c], readings: ["1": 25, "2": 0])
        XCTAssertEqual(order.ids, ["2", "1", "3"])
        order.record([a, b, c], readings: [:])
        XCTAssertEqual(order.ids, ["1", "2", "3"])
        order.record([a, b], readings: ["1": 1, "2": 14])
        XCTAssertEqual(order.ids, ["2", "1"])
    }

    func testBytesUseTheUsedPortionAndAndroidRounding() {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(DockerStats.used("100MiB / 4GiB"), 104857600)
        XCTAssertEqual(DockerStats.used(" 0.125 GB / 5 GB"), 125000000)
        XCTAssertNil(DockerStats.used("-12MB"))
        XCTAssertNil(DockerStats.used("99KBjunk"))
        XCTAssertNil(DockerStats.used(String(repeating: "9", count: 80) + "TB"))
        XCTAssertEqual(DockerStats.bytes(104857600, locale: locale), "105 MB")
        XCTAssertEqual(DockerStats.bytes(23900000, locale: locale), "23.9 MB")
        XCTAssertEqual(DockerStats.percent(7.25, locale: locale), "7.3 %")
        XCTAssertEqual(DockerStats.percent(12.5, locale: locale), "13 %")
    }

    func testStripTerminalCodesAndNeverUseAmbiguousOrStoppedRows() throws {
        let raw = Data(#"{"id":"\u001b[2J\u001b[H0123456789ab","cpuPercent":210.5,"memUsage":"1GiB","memPercent":3}"#.utf8)
        let sample = try JSONDecoder().decode(DockerStats.self, from: raw)
        let one = Overview.Service(id: "docker:0123456789ab9", name: "One", state: .running, update: false)
        let two = Overview.Service(id: "docker:0123456789ab0", name: "Two", state: .running, update: false)
        let off = Overview.Service(id: one.id, name: "Off", state: .stopped, update: false)
        XCTAssertEqual(sample.target(in: [one]), one.id)
        XCTAssertNil(sample.target(in: [one, two]))
        XCTAssertNil(sample.target(in: [off]))
    }

    func testMalformedFramesAndGraphQLErrorsNeverReplaceReadings() throws {
        for raw in [#"{"type":"next","id":"other"}"#, #"{"type":"next","id":"stats","payload":{"errors":[{}]}}"#,
                    #"{"type":"connection_ack"}"#, #"{"type":"complete","id":"stats"}"#] {
            XCTAssertThrowsError(try DockerStats.parse(Data(raw.utf8)))
        }
    }

    func testRowWithoutValuesDoesNotEndTheReadingsOfTheOthers() throws {
        let good = Data(#"{"type":"next","id":"stats","payload":{"data":{"dockerContainerStats":{"id":"a","cpuPercent":1,"memUsage":"1GiB","memPercent":3}}}}"#.utf8)
        let bad = Data(#"{"type":"next","id":"stats","payload":{"data":null,"errors":[{"message":"x"}]}}"#.utf8)
        var skipped = 0
        XCTAssertNil(try DockerStats.next(bad, skipped: &skipped))
        XCTAssertEqual(try DockerStats.next(good, skipped: &skipped)?.cpuPercent, 1)
        XCTAssertEqual(skipped, 0)
        XCTAssertThrowsError(try { for _ in 0..<200 { _ = try DockerStats.next(bad, skipped: &skipped) } }())
        XCTAssertThrowsError(try DockerStats.next(Data(#"{"type":"complete","id":"stats"}"#.utf8), skipped: &skipped))
    }

    func testSilentServerIsNoticedOnceAndForgottenWithTheFirstValue() {
        let start = ContinuousClock.now
        var silence = StatsSilence()
        silence.waiting(start)
        silence.waiting(start + .seconds(11))
        XCTAssertFalse(silence.silent)
        // Leaving the tab starts the time anew.
        silence.paused()
        silence.waiting(start + .seconds(20))
        silence.waiting(start + .seconds(31))
        XCTAssertFalse(silence.silent)
        silence.waiting(start + .seconds(32))
        XCTAssertTrue(silence.silent)
        silence.paused()
        silence.waiting(start + .seconds(60))
        XCTAssertTrue(silence.silent)
        silence.heard(start + .seconds(61))
        silence.waiting(start + .seconds(70))
        XCTAssertFalse(silence.silent)
    }
}
