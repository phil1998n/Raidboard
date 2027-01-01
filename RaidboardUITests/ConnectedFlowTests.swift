// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest

@MainActor
final class ConnectedFlowTests: XCTestCase {
    func testDashboardOpensRealTerminalAndFilesAgainstOfflineWire() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-RBOfflineServer", "-RBToolWire"]
        app.launchEnvironment["RBTestProfiles"] = UUID().uuidString
        app.launch()
        func tap(_ id: String) {
            let item = app.buttons[id].firstMatch
            XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 10), id)
            item.tap()
        }
        func login() {
            let field = app.secureTextFields["sshPassword"]
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            field.tap()
            field.typeText(String(UUID().uuidString.prefix(6)))
            tap("sshConnect")
        }
        tap("openServer")
        let field = app.textFields["serverAddress"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        field.typeText("https://dashboard.invalid\n")
        for step in ["serverNext", "serverProbe", "serverLogin", "offlineGrant", "openTerminal"] { tap(step) }
        XCTAssertTrue(app.staticTexts["sshFingerprint"].waitForExistence(timeout: 8))
        tap("sshTrust")
        login()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Terminal lab"))
            .firstMatch.waitForExistence(timeout: 8))
        tap("closeTool")
        tap("openFiles")
        login()
        tap("file-media")
        XCTAssertTrue(app.buttons["file-lab.txt"].waitForExistence(timeout: 8))
        tap("filesMenu")
        tap("Close files")
        XCTAssertTrue(app.buttons["openFiles"].waitForExistence(timeout: 8))
    }
}
