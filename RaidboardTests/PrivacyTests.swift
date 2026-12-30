// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class PrivacyTests: XCTestCase {
    func testDemoDeclaresOnlyLocalDefaults() throws {
        let path = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: path), format: nil)
        let manifest = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
        let declarations = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertEqual(declarations.count, 1)
        XCTAssertEqual(declarations.first?["NSPrivacyAccessedAPIType"] as? String, "NSPrivacyAccessedAPICategoryUserDefaults")
        XCTAssertEqual(declarations.first?["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"])
    }

    func testNoPrematureNetworkOrBackgroundCapabilities() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        for key in ["NSAppTransportSecurity", "NSBonjourServices", "NSLocalNetworkUsageDescription",
                    "UIBackgroundModes", "CFBundleURLTypes", "NSFaceIDUsageDescription"] {
            XCTAssertNil(info[key], key)
        }
    }
}
