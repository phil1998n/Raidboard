// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class LayoutTests: XCTestCase {
    func testLocalCandidateBundleVersion() {
        let bundle = Bundle.main
        XCTAssertEqual(bundle.bundleIdentifier, "io.github.phil1998n.raidboard.ios")
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, "1.0.0")
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String, "37")
    }

    func testStorageAndOverviewUseTheSameDecimalUnits() {
        for size: Int64 in [4500, 104857600, 9220000000000, 5430000000000000] {
            XCTAssertEqual(storageBytes(size), DockerStats.bytes(size))
        }
    }

    func testInvalidPreferencesRestoreSafeLayout() {
        for broken in ["", "cpu,cpu", "cpu,memory,battery,speed,other", "bad"] {
            XCTAssertNil(DashboardLayout(rawValue: broken))
        }
    }

    func testOrderAndHiddenMetricsSurviveRoundTrip() throws {
        var layout = DashboardLayout()
        layout.toggle(.cpu)
        layout.move(from: IndexSet(integer: 2), to: 0)
        let saved = try XCTUnwrap(DashboardLayout(rawValue: layout.rawValue))
        XCTAssertEqual(saved.order.first, .memory)
        XCTAssertFalse(saved.visible.contains(.cpu))
        XCTAssertEqual(saved.visible.count, 4)
        XCTAssertTrue(DashboardLayout().visible.contains(.cpu))
    }

    func testBothLegalNoticesShipOffline() throws {
        for (resource, type, marker) in [("LICENSE", nil, "END OF TERMS AND CONDITIONS"),
                                         ("ADDITIONAL-TERMS", "md", "Philipp Niebler")] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: resource, withExtension: type))
            let content = try String(contentsOf: url, encoding: .utf8)
            XCTAssertTrue(content.contains(marker))
        }
    }

    func testVisibilityRoundTripsWithoutHidingOverviewOrCurrentArea() throws {
        var tabs = TabVisibility()
        for area in DashboardArea.allCases { tabs.setVisible(false, for: area) }
        XCTAssertEqual(tabs.rawValue, "storage,containers,machines,manage")
        let restored = try XCTUnwrap(TabVisibility(rawValue: tabs.rawValue))
        XCTAssertEqual(restored, tabs)
        for selection in DashboardArea.allCases {
            for area in DashboardArea.allCases {
                XCTAssertEqual(restored.visible(area, selected: selection), area == .overview || area == selection)
            }
        }
        for area in DashboardArea.allCases { tabs.setVisible(true, for: area) }
        XCTAssertEqual(tabs, TabVisibility(rawValue: ""))
        for raw in ["overview", "storage,", "manage,manage", " storage", "machines,unknown"] {
            XCTAssertNil(TabVisibility(rawValue: raw))
        }
    }

    @MainActor func testOnlyActiveSettingsForDisplayedProfileCanMakeChanges() async throws {
        let store = OverviewStore()
        XCTAssertNil(store.settingsRequest(for: .tower))
        await store.reload(for: store.sessionID)
        let request = try XCTUnwrap(store.settingsRequest(for: .tower))
        XCTAssertTrue(store.accepts(request))
        XCTAssertNil(store.settingsRequest(for: .studio))
        await store.reload(for: store.sessionID)
        XCTAssertFalse(store.accepts(request))
        let newer = try XCTUnwrap(store.settingsRequest(for: .tower))
        store.suspend()
        XCTAssertFalse(store.accepts(newer))
        store.resume(at: Date())
        XCTAssertFalse(store.accepts(newer))
        store.switchTo(DemoReader(profile: .studio))
        await store.reload(for: store.sessionID)
        let studio = try XCTUnwrap(store.settingsRequest(for: .studio))
        XCTAssertNil(store.settingsRequest(for: .tower))
        XCTAssertFalse(store.accepts(newer))
        store.lockDemo(for: studio.session)
        XCTAssertFalse(store.accepts(studio))
        store.close()
        XCTAssertNil(store.settingsRequest(for: .studio))
    }
}
