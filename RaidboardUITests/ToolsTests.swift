// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest

/// Terminal, files, plugin, power and notifications with sample data. The
/// screens do not know the difference between these and a real server.
@MainActor
final class ToolsTests: XCTestCase {
    private func open(tools: Bool = true) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-RBOfflineServer"]
        if tools { app.launchArguments += ["-RBSampleTools"] }
        app.launchEnvironment["RBTestProfiles"] = UUID().uuidString
        app.launch()
        tap("openServer", app)
        let field = app.textFields["serverAddress"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://dashboard.invalid\n")
        for step in ["serverNext", "serverProbe", "serverLogin", "offlineGrant"] { tap(step, app) }
        XCTAssertTrue(app.buttons["serverSwitcher"].waitForExistence(timeout: 8))
        return app
    }

    private func tap(_ id: String, _ app: XCUIApplication) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 8), id)
        button.tap()
    }

    /// Lists end above the floating navigation or the home indicator.
    private func reveal(_ element: XCUIElement, _ app: XCUIApplication) {
        let limit = app.frame.maxY - 120
        for _ in 0..<8 where !element.exists || element.frame.maxY > limit { app.swipeUp() }
        XCTAssertTrue(element.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func signIn(_ app: XCUIApplication, newHost: Bool = true) {
        if newHost {
            XCTAssertTrue(app.staticTexts["sshFingerprint"].waitForExistence(timeout: 5))
            tap("sshTrust", app)
        }
        let password = app.secureTextFields["sshPassword"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText("right")
        tap("sshConnect", app)
    }

    func testWithoutToolsNothingIsOffered() {
        let app = open(tools: false)
        for id in ["openTerminal", "openFiles", "nextPlan", "hardwareCard", "wakeCard"] { XCTAssertFalse(app.buttons[id].exists, id) }
        tap("tab-manage", app)
        XCTAssertTrue(app.buttons["serverShares"].waitForExistence(timeout: 5))
        for id in ["manageFiles", "manageTerminal", "managePlugin", "managePlans"] { XCTAssertFalse(app.buttons[id].exists, id) }
    }

    func testViewOnlyHidesTerminalAndFilesButKeepsThePlugin() {
        let app = open()
        XCTAssertTrue(app.buttons["openTerminal"].waitForExistence(timeout: 5))
        tap("overviewSettings", app)
        let toggle = app.switches["viewOnly"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        tap("closeSettings", app)
        XCTAssertTrue(app.buttons["openTerminal"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["openFiles"].exists)
        tap("tab-manage", app)
        XCTAssertTrue(app.buttons["managePlugin"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["manageFiles"].exists)
        reveal(toggle, app)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["manageFiles"].waitForExistence(timeout: 5))
    }

    func testTerminalSignsInTypesAndEnds() {
        let app = open()
        tap("openTerminal", app)
        XCTAssertTrue(app.staticTexts["sshFingerprint"].waitForExistence(timeout: 5))
        tap("sshTrust", app)
        let password = app.secureTextFields["sshPassword"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText("wrong")
        tap("sshConnect", app)
        XCTAssertTrue(app.staticTexts["sshRejected"].waitForExistence(timeout: 5))
        signIn(app, newHost: false)
        let line = { (text: String) in app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
        XCTAssertTrue(line("root@Tower").waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        for key in ["l", "s"] { app.keyboards.keys[key].tap() }
        app.keyboards.buttons.matching(NSPredicate(format: "identifier ==[c] 'return'")).firstMatch.tap()
        XCTAssertTrue(line("notes.txt").waitForExistence(timeout: 5))
        tap("key-Ctrl", app)
        XCTAssertTrue(app.buttons["key-Ctrl"].isSelected)
        app.keyboards.keys["c"].tap()
        XCTAssertFalse(app.buttons["key-Ctrl"].isSelected)
        tap("closeTool", app)
        XCTAssertTrue(app.buttons["openTerminal"].waitForExistence(timeout: 5))
    }

    func testFilesBrowseCreateRenameMoveTrashAndRestore() {
        let app = open()
        tap("openFiles", app)
        signIn(app)
        XCTAssertTrue(app.buttons["file-appdata"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["newFolder"].exists)
        tap("file-media", app)
        tap("newFolder", app)
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Archive")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.buttons["file-Archive"].waitForExistence(timeout: 5))

        // One file into the new folder.
        reveal(app.buttons["more-notes.txt"], app)
        tap("more-notes.txt", app)
        app.buttons["Move"].firstMatch.tap()
        XCTAssertTrue(app.buttons["moveHere"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["moveHere"].isEnabled)
        for _ in 0..<3 where !app.buttons["file-Archive"].isHittable { app.swipeDown() }
        tap("file-Archive", app)
        XCTAssertTrue(app.buttons["moveHere"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        tap("moveHere", app)
        XCTAssertTrue(app.buttons["file-notes.txt"].waitForExistence(timeout: 5))

        // Into the trash and back. A tap in the very moment a notice leaves is lost.
        let notice = app.descendants(matching: .any)["fileNotice"].firstMatch
        XCTAssertTrue(notice.waitForNonExistence(timeout: 6))
        tap("more-notes.txt", app)
        app.buttons["Move to trash"].firstMatch.tap()
        let confirm = app.sheets.buttons["Move to trash"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["file-notes.txt"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(notice.waitForNonExistence(timeout: 6))
        tap("filesMenu", app)
        tap("openTrash", app)
        tap("trash-notes.txt", app)
        app.buttons["Restore"].firstMatch.tap()
        XCTAssertTrue(app.buttons["trash-notes.txt"].waitForNonExistence(timeout: 5))
        tap("closeTrash", app)
        XCTAssertTrue(app.buttons["file-notes.txt"].waitForExistence(timeout: 5))

        // The system back button leads through the folders.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["file-Films"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["file-notes.txt"].exists)
    }

    func testLargeFileAsksAndTransferCanBeCancelled() {
        let app = open()
        tap("openFiles", app)
        signIn(app)
        tap("file-media", app)
        let film = app.buttons["file-Holiday 2026 in the mountains.mp4"]
        reveal(film, app)
        film.tap()
        let view = app.sheets.buttons["View"].firstMatch
        XCTAssertTrue(view.waitForExistence(timeout: 5))
        view.tap()
        tap("cancelTransfer", app)
        XCTAssertTrue(app.buttons["cancelTransfer"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(film.exists)

        // A small file opens at once. The session survives the preview.
        let note = app.buttons["file-notes.txt"]
        reveal(note, app)
        note.tap()
        let done = app.buttons["QLOverlayDoneButtonAccessibilityIdentifier"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        // A tap during the opening animation is lost.
        Thread.sleep(forTimeInterval: 1.5)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(note.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.staticTexts["sshMessage"].exists)
    }

    func testPluginHistoryAndPlansAskForThePasswordOnlyForChanges() {
        let app = open()
        tap("tab-manage", app)
        reveal(app.buttons["managePlans"], app)
        tap("managePlans", app)
        reveal(app.buttons["addPlan"], app)
        tap("addPlan", app)
        XCTAssertTrue(app.buttons["savePlan"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["savePlan"].isEnabled)
        app.buttons["planTarget"].firstMatch.tap()
        app.buttons["notes"].firstMatch.tap()
        XCTAssertTrue(app.buttons["savePlan"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        tap("savePlan", app)
        signIn(app)
        let added = app.staticTexts["Restart notes"]
        XCTAssertTrue(app.buttons["sshConnect"].waitForNonExistence(timeout: 5))
        for _ in 0..<4 where !added.exists { app.swipeUp() }
        XCTAssertTrue(added.exists)
        tap("closeTool", app)
        reveal(app.buttons["manageHistory"], app)
        tap("manageHistory", app)
        tap("historyWeek", app)
        XCTAssertTrue(app.buttons["historyWeek"].isSelected)
        // Every measure has its own card, not only the first one.
        reveal(app.staticTexts["Drive temperature"].firstMatch, app)
        XCTAssertTrue(app.staticTexts["Lowest"].firstMatch.waitForExistence(timeout: 5)
                      || app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Lowest'")).firstMatch.exists)
    }

    func testRestartNeedsTheSlideBeforeAnythingConnects() {
        let app = open()
        tap("serverPowerMenu", app)
        app.buttons["Restart the server"].firstMatch.tap()
        let slide = app.descendants(matching: .any)["powerSlide"].firstMatch
        XCTAssertTrue(slide.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["sshFingerprint"].exists)
        slide.tap()
        XCTAssertFalse(app.staticTexts["sshFingerprint"].waitForExistence(timeout: 1))
        slide.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: slide.coordinate(withNormalizedOffset: CGVector(dx: 1.05, dy: 0.5)))
        signIn(app)
        XCTAssertTrue(app.descendants(matching: .any)["powerSent"].firstMatch.waitForExistence(timeout: 5))
    }

    func testServerIsRenamedAndRemovedFromTheSettings() {
        let app = open(tools: false)
        let name = app.staticTexts["serverName"].label
        tap("overviewSettings", app)
        tap("manageServers", app)
        tap("serverOptions", app)
        app.buttons["Rename"].firstMatch.tap()
        let field = app.textFields["profileNewName"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        tap("clearProfileName", app)
        field.typeText("Basement")
        tap("saveProfileName", app)
        // The same server is connected again with the new revision.
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["serverName"].label, name)
        tap("serverSwitcher", app)
        XCTAssertTrue(app.staticTexts["Basement"].waitForExistence(timeout: 5))
        tap("serverOptions", app)
        app.buttons["addAlternate"].firstMatch.tap()
        tap("cancelAlternate", app)
        XCTAssertTrue(app.buttons["serverSwitcher"].waitForExistence(timeout: 15))
        tap("serverSwitcher", app)
        tap("serverOptions", app)
        app.buttons["Remove server"].firstMatch.tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["openServer"].waitForExistence(timeout: 8))
    }

    func testLockCoversTheServerUntilItIsOpened() {
        let app = open(tools: false)
        tap("overviewSettings", app)
        let toggle = app.switches["appLock"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(toggle.value as? String, "1")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["unlockApp"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["serverSwitcher"].exists)
        tap("unlockApp", app)
        XCTAssertTrue(app.buttons["serverSwitcher"].waitForExistence(timeout: 15))
        tap("overviewSettings", app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(toggle.value as? String, "0")
    }

    func testLockEndsAnOpenTerminalAfterTheGrace() {
        let app = open()
        tap("overviewSettings", app)
        let toggle = app.switches["appLock"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(toggle.value as? String, "1")
        tap("closeSettings", app)
        tap("openTerminal", app)
        signIn(app)
        XCTAssertTrue(app.buttons["closeTool"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["sshPassword"].waitForNonExistence(timeout: 5))

        // A short look at another app keeps everything.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        XCTAssertTrue(app.buttons["closeTool"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["unlockApp"].exists)

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 33)
        app.activate()
        XCTAssertTrue(app.buttons["unlockApp"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["closeTool"].exists)
        tap("unlockApp", app)
        XCTAssertTrue(app.buttons["serverSwitcher"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["closeTool"].exists)
        // A new session, so the password is needed again.
        tap("openTerminal", app)
        XCTAssertTrue(app.staticTexts["sshFingerprint"].waitForExistence(timeout: 5) || app.secureTextFields["sshPassword"].exists)
        // The setting outlives this test and would lock all later ones.
        tap("closeTool", app)
        tap("overviewSettings", app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(toggle.value as? String, "0")
    }

    private func container(_ app: XCUIApplication) {
        tap("tab-containers", app)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'serverContainer-' AND label CONTAINS 'Running'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
    }

    func testSilentServerOffersValuesOverSSHAndKeepsThem() {
        let app = open()
        container(app)
        XCTAssertTrue(app.staticTexts["usageSilent"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["containerCPU"].exists)
        reveal(app.buttons["usageSSH"], app)
        tap("usageSSH", app)
        signIn(app)
        let cpu = app.staticTexts["containerCPU"]
        XCTAssertTrue(cpu.waitForExistence(timeout: 8))
        XCTAssertEqual(cpu.label, "13 %")
        XCTAssertEqual(app.staticTexts["containerRAM"].label, "105 MB")
        XCTAssertFalse(app.buttons["usageSSH"].exists)
        tap("tab-overview", app)
        tap("tab-containers", app)
        XCTAssertTrue(cpu.waitForExistence(timeout: 5))
    }

    func testFullLogIsSearchedFilteredAndSaved() {
        let app = open()
        container(app)
        reveal(app.buttons["fullLog"], app)
        tap("fullLog", app)
        signIn(app)
        let count = app.staticTexts["logCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 8))
        XCTAssertEqual(count.label, "400 lines")
        // Starts with the newest line.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '#399'")).firstMatch.isHittable)
        app.swipeDown()
        tap("logNewest", app)
        XCTAssertTrue(app.buttons["logNewest"].waitForNonExistence(timeout: 5))
        app.segmentedControls.buttons["Warnings and errors"].tap()
        XCTAssertTrue(count.wait(for: \.label, toEqual: "160 lines", timeout: 5))
        let search = app.textFields["logSearch"]
        search.tap()
        search.typeText("DATABASE\n")
        XCTAssertTrue(count.wait(for: \.label, toEqual: "80 lines", timeout: 5))
        tap("logSave", app)
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 8))
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(app.staticTexts["logIncomplete"].waitForExistence(timeout: 5))
    }

    func testSignInWithoutPasswordIsTurnedOnAndOffInTheSettings() {
        let app = open()
        tap("overviewSettings", app)
        let toggle = app.switches["keyLogin"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        func flip() { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap() }
        // Leaving the page changes nothing.
        flip()
        tap("closeTool", app)
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        flip()
        tap("keyLoginStart", app)
        signIn(app)
        XCTAssertTrue(app.descendants(matching: .any)["keyLoginDone"].firstMatch.waitForExistence(timeout: 5))
        tap("keyLoginClose", app)
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        flip()
        tap("keyLoginStart", app)
        tap("keyLoginClose", app)
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
    }

    func testChangingTabsShowsNoUpdateNotice() {
        let app = open()
        XCTAssertTrue(app.staticTexts["serverUptime"].waitForExistence(timeout: 8))
        for area in ["storage", "containers", "machines", "manage", "overview"] {
            tap("tab-" + area, app)
            XCTAssertFalse(app.staticTexts["serverUpdatingSince"].waitForExistence(timeout: 1.5), area)
        }
    }

    func testNotificationsAreTurnedOnPerServerAndTested() {
        let app = open()
        tap("overviewSettings", app)
        reveal(app.buttons["liveNotifications"], app)
        tap("liveNotifications", app)
        let toggle = app.switches.matching(NSPredicate(format: "identifier BEGINSWITH 'watch-'")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: toggle.label, timeout: 1))
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertFalse(app.staticTexts["alertsDenied"].exists)
        tap("testAlert", app)
        XCTAssertTrue(app.staticTexts["The test message was sent."].waitForExistence(timeout: 5))
        let unraid = app.buttons["admin-Settings/Notifications"]
        reveal(unraid, app)
        XCTAssertTrue(unraid.isEnabled)
    }

    func testWithoutChecksTheNotificationPageOffersUnraidOnly() {
        let app = open(tools: false)
        tap("overviewSettings", app)
        XCTAssertTrue(app.buttons["liveNotifications"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["livePlugin"].exists)
        reveal(app.buttons["liveNotifications"], app)
        tap("liveNotifications", app)
        XCTAssertTrue(app.buttons["admin-Settings/Notifications"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["testAlert"].exists)
        XCTAssertFalse(app.switches.firstMatch.exists)
    }

    func testPluginOpensFromTheSettingsAndReturnsThere() {
        let app = open()
        tap("overviewSettings", app)
        reveal(app.buttons["livePlugin"], app)
        tap("livePlugin", app)
        XCTAssertTrue(app.navigationBars["Raidboard plugin"].waitForExistence(timeout: 5))
        tap("closeTool", app)
        XCTAssertTrue(app.buttons["livePlugin"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testCreditsPrivacyAndEveryLicenseOpen() {
        let app = open(tools: false)
        tap("overviewSettings", app)
        reveal(app.buttons["liveLicenses"], app)
        tap("livePrivacy", app)
        XCTAssertTrue(app.staticTexts["privacySummary"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["privacyOffline"].exists)
        back(app)
        tap("liveCredits", app)
        XCTAssertTrue(app.staticTexts["Raidboard · © 2026 Philipp Niebler"].waitForExistence(timeout: 5))
        back(app)
        tap("liveLicenses", app)
        for id in ["licenseGPL", "licenseTerms", "licenseFont", "licenseIcons", "licenseSSH", "licenseOpenSSL"] {
            tap(id, app)
            XCTAssertTrue(app.staticTexts["legalStart"].waitForExistence(timeout: 5), id)
            back(app)
        }
    }

    func testLanguageChangesAtOnceAndStaysAfterARestart() {
        let app = open()
        tap("overviewSettings", app)
        reveal(app.buttons["liveLanguage"], app)
        tap("liveLanguage", app)
        tap("language-de", app)
        XCTAssertTrue(app.navigationBars["Sprache"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["language-de"].isSelected)
        tap("language-es", app)
        XCTAssertTrue(app.navigationBars["Idioma"].waitForExistence(timeout: 5))
        tap("language-de", app)
        back(app)
        XCTAssertTrue(app.navigationBars["Einstellungen"].waitForExistence(timeout: 5))
        tap("closeSettings", app)
        tap("tab-manage", app)
        XCTAssertTrue(app.staticTexts["Verwaltung"].firstMatch.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        tap("overviewSettings", app)
        XCTAssertTrue(app.navigationBars["Einstellungen"].waitForExistence(timeout: 5))
        // The choice outlives this test and would change all later ones.
        reveal(app.buttons["liveLanguage"], app)
        tap("liveLanguage", app)
        tap("language-system", app)
        XCTAssertTrue(app.navigationBars["Language"].waitForExistence(timeout: 5))
    }

    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }
}
