// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class PrivacyTests: XCTestCase {
    func testAdministrationExplainsDeviceAuthenticationInEveryLanguage() throws {
        XCTAssertNotNil(Bundle.main.infoDictionary?["NSFaceIDUsageDescription"])
        for language in ["de", "en", "es"] {
            let path = try XCTUnwrap(Bundle.main.url(forResource: "InfoPlist", withExtension: "strings",
                                                    subdirectory: nil, localization: language))
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: path), format: nil)
            let localized = try XCTUnwrap(plist as? [String: String])
            XCTAssertTrue(localized["NSFaceIDUsageDescription"]?.contains("Unraid") == true)
        }
    }

    func testDemoDeclaresOnlyLocalDefaults() throws {
        let path = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: path), format: nil)
        let manifest = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
        let declarations = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let reasons = Dictionary(uniqueKeysWithValues: declarations.compactMap { entry -> (String, [String])? in
            guard let type = entry["NSPrivacyAccessedAPIType"] as? String,
                  let why = entry["NSPrivacyAccessedAPITypeReasons"] as? [String] else { return nil }
            return (type, why)
        })
        // File dates are read for uploads the user picks and for copies kept by the app.
        XCTAssertEqual(reasons, ["NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
                                 "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1", "3B52.1"]])
        XCTAssertEqual(declarations.count, 2)
    }

    // Retain the historical inventory ID. The sole allowed exception is now
    // app refresh for opted-in warning checks, never processing or remote push.
    func testExplicitLocalNetworkPurposeWithoutATSExceptionsOrBackgroundAccess() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let purpose = try XCTUnwrap(info["NSLocalNetworkUsageDescription"] as? String)
        XCTAssertTrue(purpose.contains("Unraid"))
        for language in ["de", "en", "es"] {
            let path = try XCTUnwrap(Bundle.main.url(forResource: "InfoPlist", withExtension: "strings",
                                                     subdirectory: nil, localization: language))
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: path), format: nil)
            let localized = try XCTUnwrap(plist as? [String: String])
            XCTAssertTrue(localized["NSLocalNetworkUsageDescription"]?.contains("Unraid") == true)
        }
        XCTAssertEqual(info["NSBonjourServices"] as? [String], ["_raidboard._tcp"])
        let bundleID = try XCTUnwrap(Bundle.main.bundleIdentifier)
        XCTAssertEqual(info["UIBackgroundModes"] as? [String], ["fetch"])
        XCTAssertEqual(info["BGTaskSchedulerPermittedIdentifiers"] as? [String], [bundleID + ".warnings"])
        for key in ["NSAppTransportSecurity", "CFBundleURLTypes"] {
            XCTAssertNil(info[key], key)
        }
    }
}
