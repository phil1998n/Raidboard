// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest

@MainActor
final class ReleaseFlowTests: XCTestCase {
    private func tap(_ id: String, _ app: XCUIApplication) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 10), id)
        button.tap()
    }

    private func dashboard(busy: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-RBOfflineServer", "-RBToolWire", "-RBReleaseWire"]
        if busy { app.launchArguments.append("-RBParityBusy") }
        app.launchEnvironment["RBTestProfiles"] = UUID().uuidString
        app.launch()
        tap("openServer", app)
        let field = app.textFields["serverAddress"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("https://dashboard.invalid\n")
        for step in ["serverNext", "serverProbe", "serverLogin", "offlineGrant"] { tap(step, app) }
        return app
    }

    private func confirm(_ app: XCUIApplication) {
        tap("serverPowerMenu", app)
        tap("Restart the server", app)
        let slide = app.descendants(matching: .any)["powerSlide"].firstMatch
        XCTAssertTrue(slide.waitForExistence(timeout: 5))
        XCTAssertFalse(app.secureTextFields["sshPassword"].exists)
        slide.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: slide.coordinate(withNormalizedOffset: CGVector(dx: 1.05, dy: 0.5)))
    }

    func testRealPowerModelBlocksRunningParityBeforeLogin() {
        let app = dashboard(busy: true)
        confirm(app)
        XCTAssertTrue(app.descendants(matching: .any)["sshMessage"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.secureTextFields["sshPassword"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["powerSent"].firstMatch.exists)
    }

    func testRealPowerModelUsesWebLoginOnlyAfterSliding() {
        let app = dashboard()
        confirm(app)
        let field = app.secureTextFields["sshPassword"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(String(UUID().uuidString.prefix(6)))
        tap("sshConnect", app)
        XCTAssertTrue(app.descendants(matching: .any)["powerSent"].firstMatch.waitForExistence(timeout: 8))
    }

    func testRealWatchSwitchKeepsOptInWhenSystemPermissionIsDenied() {
        let app = dashboard()
        tap("overviewSettings", app)
        let entry = app.buttons["liveNotifications"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        for _ in 0..<6 where !entry.isHittable || entry.frame.maxY > app.frame.maxY - 100 { app.swipeUp() }
        tap("liveNotifications", app)
        XCTAssertTrue(app.staticTexts["warningAccess"].firstMatch.waitForExistence(timeout: 5))
        let toggle = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH 'watch-'")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["alertsDenied"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(toggle.value as? String, "1")
        for _ in 0..<3 where !toggle.isHittable || toggle.frame.maxY > app.frame.maxY - 85 { app.swipeUp() }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["alertsDenied"].firstMatch.waitForNonExistence(timeout: 6))
        XCTAssertEqual(toggle.value as? String, "0")
    }
}
