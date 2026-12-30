// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest

@MainActor
final class DemoFlowTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func start(_ language: String, _ locale: String, _ open: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        app.launch()
        let button = app.buttons["openDemo"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertEqual(button.label, open)
        capture("Start-" + language)
        button.tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Tower")
        return app
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func dismissSheet(in app: XCUIApplication, titled name: String) {
        // A short flick on the compact bar can leave the sheet fully presented.
        // Pull the title beyond half the screen and verify the whole sheet leaves.
        let bar = app.navigationBars[name]
        XCTAssertTrue(bar.wait(for: \.isHittable, toEqual: true, timeout: 4))
        let title = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
        title.press(forDuration: 0.15, thenDragTo: bottom)
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
    }

    func testGermanDrivesAndServices() {
        let app = start("de", "de_DE", "Demo öffnen")
        XCTAssertTrue(app.tabBars.buttons["Übersicht"].isSelected)
        XCTAssertTrue(app.staticTexts["37 von 60 TB belegt"].exists)
        XCTAssertEqual(app.buttons["demoMenu"].value as? String, "Unraid 7.4.1, läuft seit 23 Tagen")
        XCTAssertTrue(app.buttons["warning-disk3"].label.contains("Disk 3 hat Lesefehler"))
        capture("Overview-de")
        app.buttons["warning-disk3"].tap()
        XCTAssertTrue(app.navigationBars["disk3"].waitForExistence(timeout: 4))
        capture("Warning-de")
        let detail = app.descendants(matching: .any)
        XCTAssertEqual(detail["temperature"].value as? String, "49 °C")
        XCTAssertEqual(detail["readErrors"].label, "Lesefehler")
        XCTAssertEqual(detail["readErrors"].value as? String, "3")
        app.tabBars.buttons["Speicher"].tap()
        app.buttons["select-disk:disk2"].tap()
        app.buttons["drive-disk2"].tap()
        XCTAssertTrue(app.navigationBars["disk2"].waitForExistence(timeout: 4))
        XCTAssertEqual(detail["temperature"].value as? String, "Ruhezustand")
        app.tabBars.buttons["Container"].tap()
        XCTAssertTrue(app.buttons["container-immich"].waitForExistence(timeout: 4))
        capture("Containers-de")
    }

    func testCloseFromErrorStartsAFreshSession() {
        let app = start("en", "en_US", "Open demo")
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 5))
        app.buttons["demoMenu"].tap()
        app.buttons["simulate"].tap()
        XCTAssertTrue(app.buttons["retry"].waitForExistence(timeout: 5))
        let exit = app.buttons["closeDemo"]
        XCTAssertTrue(exit.waitForExistence(timeout: 3))
        XCTAssertEqual(exit.label, "Close demo")
        exit.tap()
        XCTAssertTrue(app.buttons["openDemo"].waitForExistence(timeout: 5))
        app.buttons["openDemo"].tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Tower")
        XCTAssertTrue(app.buttons["warning-disk3"].exists)
    }

    func testSpanishRetryAndExit() {
        let app = start("es", "es_ES", "Abrir demo")
        XCTAssertTrue(app.tabBars.buttons["Resumen"].isSelected)
        XCTAssertEqual(app.tabBars.buttons.allElementsBoundByIndex.map(\.label),
                       ["Resumen", "Discos", "Contenedores", "VM", "Gestión"])
        capture("Overview-es")
        app.buttons["demoMenu"].tap()
        app.buttons["simulate"].tap()
        let retry = app.buttons["retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertEqual(retry.label, "Reintentar")
        XCTAssertFalse(app.buttons["demoMenu"].exists)
        capture("Error-es")
        retry.tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        app.buttons["demoMenu"].tap()
        app.buttons["closeDemo"].tap()
        XCTAssertTrue(app.buttons["openDemo"].waitForExistence(timeout: 5))
    }

    func testArraySelectionFollowsDetailsAndResetsOnDirectEntry() {
        let app = start("de", "de_DE", "Demo öffnen")
        app.buttons["viewStorage"].tap()
        let disk3 = app.buttons["select-disk:disk3"]
        XCTAssertTrue(disk3.waitForExistence(timeout: 5))
        XCTAssertTrue(disk3.isSelected)
        XCTAssertTrue(disk3.label.contains("33"))
        XCTAssertTrue(app.staticTexts["23 TB"].exists)
        XCTAssertTrue(app.staticTexts["von 60 TB"].exists)
        XCTAssertTrue(app.staticTexts["Array läuft, 7 Laufwerke"].exists)
        XCTAssertTrue(app.buttons["drive-disk3"].label.contains("49 °C"))
        XCTAssertTrue(app.buttons["drive-disk3"].label.contains("3 Lesefehler"))
        XCTAssertFalse(app.buttons["drive-cache"].exists)
        capture("Array-de")
        let disk2 = app.buttons["select-disk:disk2"]
        disk2.tap()
        XCTAssertTrue(disk2.isSelected)
        XCTAssertTrue(app.buttons["drive-disk2"].label.contains("Ruhezustand"))
        XCTAssertFalse(app.buttons["drive-disk3"].exists)
        capture("Asleep-de")
        app.buttons["drive-disk2"].tap()
        XCTAssertTrue(app.navigationBars["disk2"].waitForExistence(timeout: 4))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(disk2.isSelected)
        app.buttons["storagePools"].tap()
        XCTAssertTrue(app.buttons["drive-cache"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["drive-disk2"].exists)
        XCTAssertTrue(app.buttons["drive-cache"].label.contains("1,36 TB frei"), app.buttons["drive-cache"].label)
        XCTAssertTrue(app.buttons["drive-cache"].label.contains("von 2 TB"))
        capture("Pools-de")
        app.buttons["drive-cache"].tap()
        XCTAssertTrue(app.navigationBars["cache"].waitForExistence(timeout: 4))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["storageArray"].tap()
        XCTAssertTrue(disk2.isSelected)
        app.tabBars.buttons["Übersicht"].tap()
        app.buttons["viewStorage"].tap()
        XCTAssertTrue(disk3.waitForExistence(timeout: 5))
        XCTAssertTrue(disk3.isSelected)
        XCTAssertFalse(app.buttons["drive-disk2"].exists)
    }

    func testSharesAndEmptyPoolsAreIsolatedAfterSwitch() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Storage"].tap()
        XCTAssertTrue(app.buttons["storageShares"].waitForExistence(timeout: 4))
        app.buttons["storageShares"].tap()
        XCTAssertTrue(app.buttons["share-s3"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["drive-disk3"].exists)
        XCTAssertTrue(app.buttons["share-s3"].label.contains("8 TB free"), app.buttons["share-s3"].label)
        XCTAssertFalse(app.buttons["share-s3"].label.contains("14 TB"))
        capture("Shares-en")
        app.buttons["share-s3"].tap()
        XCTAssertTrue(app.buttons["sampleFiles"].waitForExistence(timeout: 4))
        app.tabBars.buttons["Overview"].tap()
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 4))
        app.tabBars.buttons["Storage"].tap()
        XCTAssertTrue(app.buttons["drive-ssd1"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["sampleFiles"].exists)
        XCTAssertFalse(app.buttons["parity-history"].exists)
        app.buttons["storagePools"].tap()
        XCTAssertTrue(app.staticTexts["No pools"].exists)
        XCTAssertFalse(app.buttons["drive-cache"].exists)
        app.buttons["storageShares"].tap()
        XCTAssertTrue(app.staticTexts["This profile lacks the required read permissions."].exists)
        XCTAssertFalse(app.buttons["share-s3"].exists)
        XCTAssertFalse(app.staticTexts["No entries"].exists)
        capture("Denied-en")
    }

    func testEnglishStorage() {
        let app = start("en", "en_US", "Open demo")
        XCTAssertTrue(app.tabBars.buttons["Overview"].isSelected)
        app.tabBars.buttons["Storage"].tap()
        XCTAssertTrue(app.buttons["select-disk:disk1"].waitForExistence(timeout: 4))
        capture("Storage-en")
    }

    func testProfileSwitchDiscardsOldNavigationAndReadings() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Storage"].tap()
        app.buttons["drive-disk3"].tap()
        XCTAssertTrue(app.navigationBars["disk3"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Overview"].tap()
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Studio")
        XCTAssertFalse(app.buttons["warning-disk3"].exists)
        XCTAssertTrue(app.staticTexts["4 TB"].exists)
        XCTAssertEqual(app.buttons["demoMenu"].value as? String, "Unraid 7.4.1")
        capture("Studio-en")
        app.tabBars.buttons["Storage"].tap()
        XCTAssertFalse(app.navigationBars["disk3"].exists)
        XCTAssertTrue(app.buttons["drive-ssd1"].waitForExistence(timeout: 5))
        app.buttons["demoMenu"].tap()
        app.buttons["switch-tower"].tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Tower")
    }

    func testSettingsPersistWithoutHidingWarnings() {
        let app = start("en", "en_US", "Open demo")
        func settings() {
            app.buttons["demoMenu"].tap()
            app.buttons["settings"].tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 4))
            tapSetting("overviewLayout", in: app)
        }
        settings()
        app.buttons["Edit"].tap()
        XCTAssertEqual(app.buttons["done"].label, "Close")
        app.buttons["Done"].tap()
        app.buttons["resetLayout"].tap()
        app.buttons["confirmReset"].tap()
        let cpu = app.switches["show-cpu"].firstMatch
        XCTAssertTrue(cpu.waitForExistence(timeout: 4))
        cpu.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        app.buttons["done"].tap()
        XCTAssertTrue(app.buttons["warning-disk3"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["metric-cpu"].exists)
        app.terminate()
        app.launch()
        app.buttons["openDemo"].tap()
        XCTAssertTrue(app.buttons["warning-disk3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["metric-cpu"].exists)
        settings()
        app.buttons["resetLayout"].tap()
        app.buttons["confirmReset"].tap()
        app.buttons["done"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["metric-cpu"].waitForExistence(timeout: 5))
    }

    private func closeAlertDetail(_ app: XCUIApplication) {
        app.navigationBars.buttons.firstMatch.tap()
        let close = app.buttons["closeAlerts"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        close.tap()
        XCTAssertTrue(app.buttons["demoMenu"].wait(for: \.isHittable, toEqual: true, timeout: 4))
    }

    func testReadOnlyStorageAndNotificationArchive() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Storage"].tap()
        XCTAssertTrue(app.buttons["drive-parity"].waitForExistence(timeout: 5))
        app.buttons["storagePools"].tap()
        XCTAssertTrue(app.buttons["drive-cache"].waitForExistence(timeout: 5))
        app.buttons["storageShares"].tap()
        let share = app.buttons["share-s3"]
        if !share.isHittable { app.swipeUp() }
        XCTAssertTrue(share.isHittable)
        capture("StorageDetails-en")
        share.tap()
        XCTAssertTrue(app.navigationBars["media"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["usedShare"].exists)
        app.tabBars.buttons["Overview"].tap()
        app.buttons["overviewAlerts"].tap()
        XCTAssertTrue(app.buttons["notice-n1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["notice-n3"].exists)
        app.buttons["Archive"].tap()
        XCTAssertTrue(app.buttons["notice-n3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["notice-n1"].exists)
        capture("Archive-en")
        app.buttons["notice-n3"].tap()
        XCTAssertTrue(app.staticTexts["noticeBody"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.links.firstMatch.exists)
    }

    func testContainerSearchAndFilterFromManage() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Manage"].tap()
        tapSetting("manageContainers", in: app)
        let search = app.textFields["containerSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2 updates ready"].exists)
        XCTAssertTrue(app.buttons["updateAll"].isHittable)
        func filter(_ label: String) {
            app.buttons["containerFilter"].tap()
            app.buttons[label].tap()
        }
        filter("With update")
        XCTAssertTrue(app.buttons["container-immich"].exists)
        XCTAssertTrue(app.buttons["container-jellyfin"].exists)
        XCTAssertFalse(app.buttons["container-adguard-home"].exists)
        search.tap()
        search.typeText("  ImMi  \n")
        XCTAssertTrue(app.buttons["container-immich"].exists)
        XCTAssertFalse(app.buttons["container-jellyfin"].exists)
        XCTAssertFalse(app.buttons["updateAll"].exists)
        capture("Search-en")
        filter("Stopped")
        XCTAssertTrue(app.staticTexts["No container matches."].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["clearContainerSearch"].isHittable)
        app.buttons["clearContainerSearch"].tap()
        XCTAssertTrue(app.buttons["container-minecraft"].exists)
        XCTAssertFalse(app.buttons["container-immich"].exists)
        filter("Running")
        XCTAssertTrue(app.buttons["container-immich"].exists)
        XCTAssertFalse(app.buttons["container-minecraft"].exists)
        filter("All")
        XCTAssertTrue(app.buttons["container-minecraft"].exists)
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 4))
        app.tabBars.buttons["Containers"].tap()
        XCTAssertFalse(search.exists)
        XCTAssertFalse(app.buttons["updateAll"].exists)
        XCTAssertFalse(app.buttons["checkUpdates"].exists)
        XCTAssertFalse(app.buttons["container-immich"].exists)
    }

    func testContainerUpdateCancellationAndFreshSession() {
        let app = start("de", "de_DE", "Demo öffnen")
        app.tabBars.buttons["Container"].tap()
        let action = app.buttons["updateAll"]
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2 Updates bereit"].exists)
        capture("Updates-de")
        action.tap()
        let confirm = app.buttons["confirmUpdates"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["updateProfile"].value as? String, "Demo-Tower")
        XCTAssertTrue(app.staticTexts["immich"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["jellyfin"].firstMatch.exists)
        capture("Confirm-de")
        app.buttons["cancelUpdates"].tap()
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 5))
        action.tap()
        confirm.tap()
        XCTAssertTrue(app.staticTexts["updateProgress"].waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(confirm.exists)
        XCTAssertFalse(app.staticTexts["updateProgress"].exists)
        app.buttons["checkUpdates"].tap()
        XCTAssertTrue(app.staticTexts["updateChecked"].waitForExistence(timeout: 7))
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 5))
        action.tap()
        confirm.tap()
        XCTAssertTrue(app.staticTexts["updatesCompleted"].waitForExistence(timeout: 8))
        XCTAssertFalse(action.exists)
        XCTAssertFalse(app.staticTexts["2 Updates bereit"].exists)
        capture("Completed-de")
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 4))
        app.buttons["demoMenu"].tap()
        app.buttons["switch-tower"].tap()
        XCTAssertTrue(app.staticTexts["23 TB"].waitForExistence(timeout: 4))
        app.tabBars.buttons["Container"].tap()
        XCTAssertTrue(action.waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["updatesCompleted"].exists)
    }

    func testContainerSingleUpdateAndPinRemainConsistent() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Containers"].tap()
        XCTAssertTrue(app.buttons["updateAll"].waitForExistence(timeout: 5))
        tapSetting("container-immich", in: app)
        XCTAssertTrue(app.buttons["updateOne"].waitForExistence(timeout: 4))
        app.buttons["pin"].tap()
        XCTAssertEqual(app.buttons["pin"].label, "Unpin")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Pinned"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons.matching(identifier: "container-immich").count, 1)
        tapSetting("container-immich", in: app)
        app.buttons["pin"].tap()
        app.buttons["updateOne"].tap()
        let confirm = app.buttons["confirmUpdates"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["jellyfin"].exists)
        confirm.tap()
        XCTAssertTrue(app.buttons["updateOne"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.navigationBars["immich"].wait(for: \.isHittable, toEqual: true, timeout: 7))
        XCTAssertFalse(app.staticTexts["Update available"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 update ready"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["jellyfin"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Pinned"].exists)
    }

    func testDockerDetailsNeverShowUnrequestedData() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Containers"].tap()
        let row = app.buttons["container-immich"]
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        row.tap()
        XCTAssertTrue(app.navigationBars["immich"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["logSize"].exists)
        app.buttons["measure"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["logSize"].waitForExistence(timeout: 4))
        app.buttons["pin"].tap()
        XCTAssertEqual(app.buttons["pin"].label, "Unpin")
        capture("Container-en")
        app.buttons["pin"].tap()
        app.buttons["logs"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 4))
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText("request 12")
        XCTAssertTrue(app.staticTexts["demo: request 12 handled in 53 ms"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["demo: request 1 handled in 20 ms"].exists)
    }

    func testDemoWarningIsLocalAndDoesNotSurviveProfileChanges() {
        let app = start("en", "en_US", "Open demo")
        app.buttons["overviewAlerts"].tap()
        app.buttons["Archive"].tap()
        app.buttons["notice-n3"].tap()
        XCTAssertTrue(app.staticTexts["noticeBody"].waitForExistence(timeout: 4))
        closeAlertDetail(app)
        app.buttons["demoMenu"].tap()
        app.buttons["sampleWarning"].tap()
        XCTAssertTrue(app.buttons["newWarning"].waitForExistence(timeout: 5))
        capture("NewWarning-en")
        app.buttons["newWarning"].tap()
        XCTAssertTrue(app.buttons["notice-sample"].waitForExistence(timeout: 4))
        capture("Unread-en")
        app.buttons["notice-sample"].tap()
        XCTAssertTrue(app.staticTexts["noticeBody"].waitForExistence(timeout: 4))
        closeAlertDetail(app)
        XCTAssertFalse(app.buttons["newWarning"].exists)
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        app.buttons["overviewAlerts"].tap()
        XCTAssertTrue(app.staticTexts["This profile lacks the required read permissions."].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["notice-sample"].exists)
    }

    func testPluginHardwareAndHistoryAreReadOnly() {
        let app = start("en", "en_US", "Open demo")
        app.buttons["demoMenu"].tap()
        app.buttons["plugin"].tap()
        XCTAssertTrue(app.navigationBars["Raidboard Plugin"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Intel UHD Graphics 770"].exists)
        capture("Plugin-en")
        app.buttons["history"].tap()
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.descendants(matching: .any)["historyChart"].exists)
        XCTAssertTrue(app.staticTexts["Every 5 minutes"].exists)
        let metric = app.buttons["historyMetric"]
        metric.tap()
        app.buttons["disk3"].tap()
        XCTAssertTrue(app.staticTexts["historyGaps"].waitForExistence(timeout: 3))
        capture("HistoryDay-en")
        let range = app.staticTexts["historyRange"]
        XCTAssertTrue(range.waitForExistence(timeout: 3))
        XCTAssertTrue(range.label.contains("Dec"))
        XCTAssertEqual(range.label.filter { $0 == ":" }.count, 2)
        let dayRange = range.label
        app.buttons["7 d"].tap()
        XCTAssertTrue(app.staticTexts["Every 30 minutes"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["historyGaps"].exists)
        app.buttons["8 wk"].tap()
        XCTAssertTrue(app.staticTexts["Every 3 hours"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["historyGaps"].exists)
        XCTAssertNotEqual(range.label, dayRange)
        capture("History-en")
        metric.tap()
        app.buttons["GPU load"].tap()
        XCTAssertFalse(app.staticTexts["historyGaps"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["historyChart"].exists)
        XCTAssertFalse(app.buttons["Restart"].exists)
    }

    func testSimulationIsLocalAndCancelledOnBackground() {
        let app = start("en", "en_US", "Open demo")
        func openSimulation() {
            let menu = app.buttons["demoMenu"]
            XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 5))
            menu.tap()
            XCTAssertTrue(app.buttons["simulation"].waitForExistence(timeout: 4))
            app.buttons["simulation"].tap()
            XCTAssertTrue(app.buttons["practice-container"].waitForExistence(timeout: 4))
        }
        openSimulation()
        let stop = app.buttons["practice-container"]
        XCTAssertEqual(stop.label, "Simulate stop")
        stop.tap()
        let confirm = app.buttons["practice-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        app.buttons["practice-cancel"].tap()
        XCTAssertEqual(stop.label, "Simulate stop")
        stop.tap()
        confirm.tap()
        XCTAssertTrue(app.buttons["practice-container"].waitForExistence(timeout: 4))
        XCTAssertEqual(stop.label, "Simulate start")
        capture("Simulation-en")
        app.buttons["practice-vm"].tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 6))
        XCTAssertFalse(confirm.exists)
        openSimulation()
        XCTAssertEqual(stop.label, "Simulate stop")
        stop.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        dismissSheet(in: app, titled: "Practice actions")
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        openSimulation()
        XCTAssertFalse(confirm.exists)
        XCTAssertEqual(stop.label, "Simulate stop")
        app.buttons["practice-close"].tap()
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 5))
        app.buttons["demoMenu"].tap()
        XCTAssertTrue(app.buttons["switch-tower"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["simulation"].exists)
    }

    func testStoredSMARTAndParityHistory() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Storage"].tap()
        app.buttons["select-disk:disk2"].tap()
        app.buttons["drive-disk2"].tap()
        XCTAssertTrue(app.buttons["smart-report"].waitForExistence(timeout: 4))
        app.buttons["smart-report"].tap()
        XCTAssertTrue(app.staticTexts["Saved reading · Drive asleep"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Wake"].exists)
        capture("Sleeping-en")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.swipeUp()
        let history = app.buttons["parity-history"]
        if !history.isHittable { app.swipeUp() }
        XCTAssertTrue(history.waitForExistence(timeout: 4))
        history.tap()
        XCTAssertTrue(app.staticTexts["Canceled"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Completed"].firstMatch.exists)
        capture("Parity-en")
    }

    func testMediaSampleCopyAbortRetryConflictAndExit() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Storage"].tap()
        app.buttons["storageShares"].tap()
        let media = app.buttons["share-s3"]
        for _ in 0..<3 where !media.isHittable { app.swipeUp() }
        XCTAssertTrue(media.isHittable)
        media.tap()
        let open = app.buttons["sampleFiles"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        let original = app.buttons["file-Notes.txt"]
        let copy = app.buttons["file-Notes (2).txt"]
        XCTAssertTrue(original.waitForExistence(timeout: 4))
        original.tap()
        let preview = app.staticTexts["sampleText"]
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        let text = preview.label
        XCTAssertFalse(text.isEmpty)
        let start = app.buttons["copySample"]
        start.tap()
        let cancel = app.buttons["cancelSample"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 4))
        cancel.tap()
        XCTAssertTrue(app.staticTexts["Canceled"].waitForExistence(timeout: 4))
        XCTAssertEqual(preview.label, text)
        start.tap()
        XCTAssertTrue(app.staticTexts["copyComplete"].waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.staticTexts["copyConflict"].waitForExistence(timeout: 4))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        XCTAssertTrue(original.exists)
        capture("Files-en")
        copy.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        XCTAssertEqual(preview.label, text)
        XCTAssertFalse(start.exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["closeFiles"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 4))
        open.tap()
        XCTAssertTrue(original.waitForExistence(timeout: 4))
        XCTAssertFalse(copy.exists)
    }

    func testLeavingAnActiveSampleCopyCannotPublishPartialResults() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Storage"].tap()
        app.buttons["storageShares"].tap()
        let media = app.buttons["share-s3"]
        for _ in 0..<3 where !media.isHittable { app.swipeUp() }
        media.tap()
        let open = app.buttons["sampleFiles"]
        let original = app.buttons["file-Notes.txt"]
        let copy = app.buttons["file-Notes (2).txt"]
        func begin() {
            XCTAssertTrue(original.waitForExistence(timeout: 5))
            XCTAssertFalse(copy.exists)
            original.tap()
            app.buttons["copySample"].tap()
            XCTAssertTrue(app.buttons["cancelSample"].waitForExistence(timeout: 3))
        }
        open.tap()
        begin()
        app.navigationBars.buttons.firstMatch.tap()
        begin()
        dismissSheet(in: app, titled: "Notes.txt")
        XCTAssertTrue(app.buttons["closeFiles"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["cancelSample"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 5))
        open.tap()
        begin()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(open.waitForExistence(timeout: 6))
        XCTAssertTrue(open.isHittable)
        open.tap()
        begin()
        app.buttons["cancelSample"].tap()
        XCTAssertTrue(app.staticTexts["Canceled"].waitForExistence(timeout: 4))
    }

    func testOfflineConnectionCheckRequiresFreshEvidenceAfterChange() {
        let app = start("en", "en_US", "Open demo")
        app.buttons["demoMenu"].tap()
        app.buttons["settings"].tap()
        let show = app.buttons["demoConnection"]
        XCTAssertTrue(show.waitForExistence(timeout: 4))
        if !show.isHittable { app.swipeUp() }
        show.tap()
        let run = app.buttons["checkSample"]
        let reading = app.staticTexts["checkedReading"]
        XCTAssertFalse(reading.exists)
        run.tap()
        XCTAssertTrue(reading.waitForExistence(timeout: 4))
        XCTAssertTrue(reading.label.contains("23 TB"))
        app.buttons["changeSampleNetwork"].tap()
        XCTAssertFalse(reading.exists)
        run.tap()
        XCTAssertTrue(reading.waitForExistence(timeout: 4))
        app.buttons["Remote"].tap()
        XCTAssertFalse(reading.exists)
        run.tap()
        XCTAssertTrue(reading.waitForExistence(timeout: 4))
        app.buttons["replaceSampleCertificate"].tap()
        XCTAssertFalse(reading.exists)
        run.tap()
        XCTAssertTrue(app.staticTexts["changedCertificate"].waitForExistence(timeout: 4))
        XCTAssertFalse(reading.exists)
        capture("Certificate-en")
        app.buttons["Local"].tap()
        run.tap()
        XCTAssertTrue(reading.waitForExistence(timeout: 4))
        app.buttons["Remote"].tap()
        XCTAssertFalse(reading.exists)
        run.tap()
        XCTAssertTrue(app.staticTexts["changedCertificate"].waitForExistence(timeout: 4))
        app.buttons["restoreSample"].tap()
        XCTAssertFalse(reading.exists)
        run.tap()
        XCTAssertTrue(reading.waitForExistence(timeout: 4))
    }

    func testNetworkRatesUPSAndRestrictedProfile() {
        let app = start("en", "en_US", "Open demo")
        app.swipeUp()
        let network = app.buttons["metric-network"]
        XCTAssertTrue(network.waitForExistence(timeout: 4))
        network.tap()
        XCTAssertTrue(app.staticTexts["192.0.2.10"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["38 MB/s"].exists)
        XCTAssertTrue(app.staticTexts["6.4 MB/s"].exists)
        XCTAssertFalse(app.staticTexts["veth123"].exists)
        capture("Network-en")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["metric-battery"].tap()
        XCTAssertTrue(app.staticTexts["Back-UPS ES 700G"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["73 W"].exists)
        XCTAssertTrue(app.staticTexts["Online"].exists)
        capture("Power-en")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertFalse(network.exists)
        XCTAssertFalse(app.buttons["metric-battery"].exists)
    }

    func testFolderTrashCancelConflictRestoreAndDiscard() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Storage"].tap()
        app.buttons["storageShares"].tap()
        let media = app.buttons["share-s3"]
        for _ in 0..<3 where !media.isHittable { app.swipeUp() }
        media.tap()
        let open = app.buttons["sampleFiles"]
        func tap(_ key: String) {
            let item = app.buttons[key]
            XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 5), key)
            item.tap()
        }
        func back() { app.navigationBars.buttons.firstMatch.tap() }
        open.tap()
        tap("folder-Trips")
        tap("folder-Lake")
        tap("file-View.txt")
        let preview = app.staticTexts["sampleText"]
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        let original = preview.label
        XCTAssertFalse(original.isEmpty)
        back()
        back()
        tap("trashEntry")
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["folder-Lake"].exists)
        tap("trashEntry")
        app.alerts.buttons["Move to Trash"].tap()
        XCTAssertTrue(app.buttons["folder-Trips"].waitForNonExistence(timeout: 3))
        tap("newFolder")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText("Trips")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.buttons["folder-Trips"].waitForExistence(timeout: 4))
        capture("Folders-en")
        tap("folder-Trips")
        tap("trashEntry")
        app.alerts.buttons["Move to Trash"].tap()
        tap("sampleTrash")
        XCTAssertTrue(app.buttons["restore-Trips-2"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["restore-Trips-1"].exists)
        capture("Trash-en")
        tap("erase-Trips-2")
        XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "#2")).firstMatch.exists)
        app.alerts.buttons["Cancel"].tap()
        tap("restore-Trips-2")
        XCTAssertTrue(app.buttons["restore-Trips-2"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["restoredPath"].label, "media / Trips")
        tap("restore-Trips-1")
        XCTAssertTrue(app.staticTexts["restoredPath"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["restoredPath"].label.contains("Trips (2)"))
        XCTAssertFalse(app.buttons["restore-Trips-1"].exists)
        back()
        XCTAssertTrue(app.buttons["folder-Trips"].exists)
        tap("folder-Trips (2)")
        tap("folder-Lake")
        tap("file-View.txt")
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        XCTAssertEqual(preview.label, original)
        back()
        back()
        back()
        tap("closeFiles")
        tap("sampleFiles")
        XCTAssertTrue(app.buttons["folder-Trips"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["folder-Trips (2)"].exists)
    }

    func testFileTrashConfirmationExpiresOnBackground() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Storage"].tap()
        app.buttons["storageShares"].tap()
        let media = app.buttons["share-s3"]
        for _ in 0..<3 where !media.isHittable { app.swipeUp() }
        media.tap()
        let open = app.buttons["sampleFiles"]
        open.tap()
        let note = app.buttons["file-Notes.txt"]
        XCTAssertTrue(note.waitForExistence(timeout: 4))
        note.tap()
        app.buttons["trashEntry"].tap()
        XCTAssertTrue(app.alerts.buttons["Move to Trash"].waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        open.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 4))
        note.tap()
        app.buttons["trashEntry"].tap()
        app.alerts.buttons["Move to Trash"].tap()
        let trash = app.buttons["sampleTrash"]
        XCTAssertTrue(trash.waitForExistence(timeout: 4))
        XCTAssertFalse(note.exists)
        trash.tap()
        let erase = app.buttons["erase-Notes.txt-1"]
        XCTAssertTrue(erase.waitForExistence(timeout: 4))
        erase.tap()
        app.alerts.buttons["Delete permanently"].tap()
        XCTAssertTrue(erase.waitForNonExistence(timeout: 4))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertFalse(note.exists)
    }

    private func lockDemo(_ app: XCUIApplication) {
        app.buttons["demoMenu"].tap()
        let button = app.buttons["lockDemo"]
        XCTAssertTrue(button.waitForExistence(timeout: 4))
        button.tap()
        assertLocked(app)
    }

    private func assertLocked(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["requestUnlock"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.buttons["demoMenu"].exists)
        XCTAssertFalse(app.staticTexts["23 TB"].exists)
        XCTAssertFalse(app.buttons["demoMenu"].exists)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.buttons["warning-disk3"].exists)
    }

    private func acceptSample(_ app: XCUIApplication) {
        app.buttons["requestUnlock"].tap()
        let confirm = app.buttons["approveUnlock"]
        XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 4))
        confirm.tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
    }

    func testDemoLockDenialCancellationAndProfileChange() {
        let app = start("en", "en_US", "Open demo")
        lockDemo(app)
        capture("Lock-en")
        for action in ["denyUnlock", "unavailableUnlock", "cancelUnlock"] {
            app.buttons["requestUnlock"].tap()
            XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 4))
            app.buttons[action].tap()
            assertLocked(app)
            XCTAssertTrue(app.staticTexts["unlockFeedback"].exists)
        }
        app.buttons["requestUnlock"].tap()
        XCTAssertTrue(app.buttons["approveUnlock"].waitForExistence(timeout: 4))
        capture("Unlock-en")
        XCUIDevice.shared.press(.home)
        app.activate()
        assertLocked(app)
        XCTAssertFalse(app.buttons["approveUnlock"].exists)
        acceptSample(app)
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Tower")
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        assertLocked(app)
        acceptSample(app)
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Studio")
        XCTAssertTrue(app.staticTexts["4 TB"].exists)
        lockDemo(app)
        app.buttons["closeDemo"].tap()
        XCTAssertTrue(app.buttons["openDemo"].waitForExistence(timeout: 4))
        app.buttons["openDemo"].tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Tower")
    }

    func testDemoLockShortSheetBreakAndLongDetailBreak() {
        let app = start("en", "en_US", "Open demo")
        lockDemo(app)
        acceptSample(app)
        app.buttons["demoMenu"].tap()
        app.buttons["plugin"].tap()
        XCTAssertTrue(app.staticTexts["Intel UHD Graphics 770"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["demoMenu"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.staticTexts["Intel UHD Graphics 770"].exists)
        app.buttons["warning-disk3"].tap()
        XCTAssertTrue(app.navigationBars["disk3"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        // Exercise the real background interval, independent of the injected model clock.
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
        Thread.sleep(forTimeInterval: 32)
        app.activate()
        assertLocked(app)
        XCTAssertFalse(app.navigationBars["disk3"].exists)
        acceptSample(app)
        XCTAssertTrue(app.tabBars.buttons["Overview"].isSelected)
        XCTAssertFalse(app.navigationBars["disk3"].exists)
    }

    func testDemoLockMissingResponseExpiresAndAllowsFreshAttempt() {
        let app = start("en", "en_US", "Open demo")
        lockDemo(app)
        app.buttons["requestUnlock"].tap()
        XCTAssertTrue(app.buttons["approveUnlock"].waitForExistence(timeout: 4))
        let feedback = app.staticTexts["unlockFeedback"]
        XCTAssertTrue(feedback.waitForExistence(timeout: 36))
        XCTAssertEqual(feedback.label, "Request expired. Try again.")
        assertLocked(app)
        XCTAssertFalse(app.buttons["approveUnlock"].exists)
        acceptSample(app)
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Tower")
    }

    private func openFilePractice() -> XCUIApplication {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["Storage"].tap()
        app.buttons["storageShares"].tap()
        let media = app.buttons["share-s3"]
        for _ in 0..<3 where !media.isHittable { app.swipeUp() }
        media.tap()
        let open = app.buttons["sampleFiles"]
        XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 5))
        open.tap()
        return app
    }

    private func tapFileButton(_ key: String, in app: XCUIApplication) {
        let button = app.buttons[key]
        XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), key)
        button.tap()
    }

    func testRenameAndMoveSampleIntoNestedFolder() {
        let app = openFilePractice()
        func tap(_ key: String) { tapFileButton(key, in: app) }
        tap("file-Notes.txt")
        let preview = app.staticTexts["sampleText"]
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        let original = preview.label
        tap("moveItem")
        let name = app.textFields["moveName"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.tap()
        name.typeText("Playlist.txt\n")
        tap("applyMove")
        XCTAssertTrue(app.staticTexts["moveError"].waitForExistence(timeout: 4))
        tap("clearMoveName")
        name.tap()
        name.typeText("Lake.txt\n")
        tap("moveDestination")
        tap("media / Trips / Lake")
        capture("Move-en")
        tap("applyMove")
        XCTAssertTrue(app.buttons["folder-Trips"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["file-Notes.txt"].exists)
        XCTAssertTrue(app.buttons["file-Playlist.txt"].exists)
        tap("folder-Trips")
        tap("folder-Lake")
        tap("file-Lake.txt")
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        XCTAssertEqual(preview.label, original)
        XCTAssertFalse(app.buttons["copySample"].exists)
    }

    func testOtherSampleDrivePreservesOriginalAndCancelsBeforePublication() {
        let app = openFilePractice()
        func tap(_ key: String) { tapFileButton(key, in: app) }
        tap("folder-Trips")
        tap("moveItem")
        tap("moveDestination")
        tap("Backup")
        XCTAssertTrue(app.staticTexts["keepsOriginal"].waitForExistence(timeout: 4))
        tap("applyMove")
        tap("cancelMove")
        XCTAssertTrue(app.staticTexts["moveError"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["moveError"].label, "Canceled")
        tap("applyMove")
        XCTAssertTrue(app.staticTexts["moveComplete"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["folder-Trips"].exists)
        capture("Source-en")
        tap("Backup")
        tap("folder-Trips")
        tap("folder-Lake")
        tap("file-View.txt")
        let preview = app.staticTexts["sampleText"]
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        let original = preview.label
        for _ in 0..<3 { app.navigationBars.buttons.firstMatch.tap() }
        tap("media")
        tap("folder-Trips")
        tap("folder-Lake")
        tap("file-View.txt")
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        XCTAssertEqual(preview.label, original)
    }

    func testFolderErrorBelongsOnlyToCurrentDrive() {
        let app = openFilePractice()
        tapFileButton("newFolder", in: app)
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText("Trips")
        app.alerts.buttons["Create"].tap()
        let conflict = app.staticTexts["That name is already in use."]
        XCTAssertTrue(conflict.waitForExistence(timeout: 4))
        tapFileButton("Backup", in: app)
        XCTAssertTrue(app.staticTexts["No entries"].waitForExistence(timeout: 4))
        XCTAssertFalse(conflict.exists)
    }

    func testPublishedDestinationDoesNotOutliveMovedSource() {
        let app = openFilePractice()
        func tap(_ key: String) { tapFileButton(key, in: app) }
        tap("folder-Trips")
        tap("moveItem")
        let name = app.textFields["moveName"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.tap()
        name.typeText("Photos\n")
        tap("moveDestination")
        tap("Backup")
        tap("applyMove")
        let notice = app.staticTexts["moveComplete"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        let fullPathVisible = app.staticTexts["Backup / Photos"].exists
        tap("folder-Trips")
        tap("trashEntry")
        app.alerts.buttons["Move to Trash"].tap()
        XCTAssertTrue(app.buttons["folder-Trips"].waitForNonExistence(timeout: 4))
        XCTAssertFalse(notice.exists)
        XCTAssertTrue(fullPathVisible)
        tap("Backup")
        tap("folder-Photos")
        XCTAssertTrue(app.buttons["folder-Lake"].waitForExistence(timeout: 4))
    }

    #if targetEnvironment(simulator)
    // Inspect the rendered surface, independently of the selected segment and stored value.
    private func checkSurface(light: Bool, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let deadline = Date().addingTimeInterval(4)
        var consecutive = 0
        repeat {
            let shot = XCUIScreen.main.screenshot()
            let image = try XCTUnwrap(shot.image.cgImage)
            var pixels = [UInt8](repeating: 0, count: 64 * 64)
            try pixels.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 64, height: 64,
                    bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
            }
            let bright = Double(pixels.filter { $0 > 165 }.count) / Double(pixels.count)
            consecutive = (light ? bright > 0.4 : bright < 0.2) ? consecutive + 1 : 0
            if consecutive == 2 || Date() >= deadline {
                let attachment = XCTAttachment(screenshot: shot)
                attachment.name = name
                attachment.lifetime = .keepAlways
                add(attachment)
                XCTAssertEqual(consecutive, 2, "\(name) bright fraction \(bright), expected light = \(light)",
                               file: file, line: line)
                return
            }
            Thread.sleep(forTimeInterval: 0.2)
        } while true
    }

    func testSystemAppearanceWithoutExplicitSelection() throws {
        let device = XCUIDevice.shared
        let previous = device.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = previous }
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-theme", "system"]
        app.launch()
        XCTAssertTrue(app.buttons["openDemo"].waitForExistence(timeout: 6))
        app.buttons["openDemo"].tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        try checkSurface(light: previous != .dark, "Automatic-en")
        device.appearance = previous == .dark ? .light : .dark
        XCTAssertNotEqual(device.appearance, previous)
        try checkSurface(light: previous == .dark, "AutomaticChanged-en")
    }

    func testThemeChangesRenderedSettingsDashboardAndStorage() throws {
        let device = XCUIDevice.shared
        let previous = device.appearance
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = previous }
        device.appearance = .light
        let app = start("en", "en_US", "Open demo")
        func settings() {
            app.buttons["demoMenu"].tap()
            app.buttons["settings"].tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 4))
        }
        func closeSettings() {
            app.buttons["done"].tap()
            XCTAssertTrue(app.buttons["demoMenu"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        }
        func restartDemo() {
            app.terminate()
            app.launch()
            XCTAssertTrue(app.buttons["openDemo"].waitForExistence(timeout: 6))
            app.buttons["openDemo"].tap()
            XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        }
        let options = app.segmentedControls.buttons
        settings()
        options["System"].tap()
        try checkSurface(light: true, "SettingsSystem-en")
        options["Light"].tap()
        try checkSurface(light: true, "SettingsLight-en")
        options["Dark"].tap()
        try checkSurface(light: false, "SettingsDark-en")
        closeSettings()
        try checkSurface(light: false, "OverviewDark-en")
        app.tabBars.buttons["Storage"].tap()
        XCTAssertTrue(app.buttons["drive-disk3"].waitForExistence(timeout: 5))
        try checkSurface(light: false, "StorageDark-en")
        restartDemo()
        try checkSurface(light: false, "RestartDark-en")
        settings()
        XCTAssertTrue(options["Dark"].isSelected)
        options["System"].tap()
        try checkSurface(light: true, "BackToSystem-en")
        device.appearance = .dark
        try checkSurface(light: false, "SystemDark-en")
        options["Light"].tap()
        try checkSurface(light: true, "OverrideLight-en")
        closeSettings()
        try checkSurface(light: true, "OverviewLight-en")
        settings()
        options["System"].tap()
        try checkSurface(light: false, "BackToDarkSystem-en")
        closeSettings()
        try checkSurface(light: false, "OverviewSystemDark-en")
        device.appearance = .light
        try checkSurface(light: true, "OverviewSystemLight-en")
        app.tabBars.buttons["Storage"].tap()
        XCTAssertTrue(app.buttons["drive-disk3"].waitForExistence(timeout: 5))
        device.appearance = .dark
        try checkSurface(light: false, "StorageSystemDark-en")
        restartDemo()
        try checkSurface(light: false, "RestartSystemDark-en")
        device.appearance = .light
        try checkSurface(light: true, "RestartSystemLight-en")
    }
    #endif

    func testWelcomeOffersLocalDemoAndAttribution() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
        XCTAssertTrue(app.buttons["openDemo"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Dein Server in der Hosentasche"].exists)
        XCTAssertTrue(app.staticTexts["Freies Projekt, nicht von Lime Technology."].exists)
        XCTAssertTrue(app.buttons["openDemo"].isHittable)
        app.buttons["credits"].tap()
        XCTAssertTrue(app.staticTexts["Raidboard · © 2026 Philipp Niebler"].waitForExistence(timeout: 4))
        app.buttons["closeCredits"].tap()
        XCTAssertTrue(app.buttons["openDemo"].wait(for: \.isHittable, toEqual: true, timeout: 4))
        app.buttons["openDemo"].tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        app.buttons["demoMenu"].tap()
        app.buttons["closeDemo"].tap()
        XCTAssertTrue(app.staticTexts["Dein Server in der Hosentasche"].waitForExistence(timeout: 4))
    }

    #if targetEnvironment(simulator)
    func testLandscapeWelcomeAtLargeTextSize() {
        let prior = XCUIDevice.shared.orientation
        addTeardownBlock { @MainActor in
            XCUIDevice.shared.orientation = prior.isLandscape ? prior : .portrait
        }
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(es)", "-AppleLocale", "es_ES",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["openDemo"].waitForExistence(timeout: 5))
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        XCTAssertTrue(app.staticTexts["Tu servidor en el bolsillo"].exists)
        capture("StartWide-es")
        let enter = app.buttons["openDemo"]
        for _ in 0..<4 where !enter.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(enter.isHittable)
        enter.tap()
        let storage = app.buttons["viewStorage"]
        XCTAssertTrue(storage.waitForExistence(timeout: 5))
        for _ in 0..<4 where !storage.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(storage.isHittable)
        storage.tap()
        XCTAssertTrue(app.buttons["select-disk:disk1"].waitForExistence(timeout: 5))
    }
    #endif

    func testServerHeaderAndStorageShortcutDiscardPreviousDetails() {
        let app = start("en", "en_US", "Open demo")
        let storage = app.buttons["viewStorage"]
        XCTAssertTrue(storage.waitForExistence(timeout: 4))
        XCTAssertEqual(storage.label, "View storage")
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Tower")
        let warning = app.buttons["warning-disk3"]
        XCTAssertTrue(warning.label.contains("Disk 3 has read errors"), warning.label)
        XCTAssertTrue(warning.label.contains("3 read errors"), warning.label)
        XCTAssertTrue(warning.label.contains("49 °C"), warning.label)
        storage.tap()
        app.buttons["drive-disk3"].tap()
        XCTAssertTrue(app.navigationBars["disk3"].waitForExistence(timeout: 4))
        app.tabBars.buttons["Overview"].tap()
        storage.tap()
        XCTAssertTrue(app.buttons["select-disk:disk1"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.navigationBars["disk3"].exists)
        app.tabBars.buttons["Overview"].tap()
        app.buttons["overviewAlerts"].tap()
        app.buttons["Archive"].tap()
        app.buttons["notice-n3"].tap()
        XCTAssertTrue(app.staticTexts["noticeBody"].waitForExistence(timeout: 4))
        closeAlertDetail(app)
        app.buttons["overviewAlerts"].tap()
        XCTAssertTrue(app.buttons["Archive"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["noticeBody"].exists)
        app.buttons["closeAlerts"].tap()
        app.buttons["overviewSettings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 4))
        app.buttons["done"].tap()
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["23 TB"].exists)
        XCTAssertFalse(warning.exists)
        storage.tap()
        XCTAssertTrue(app.buttons["drive-ssd1"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["drive-disk3"].exists)
    }

    func testCompactGermanServerHeadingAtStandardTextSize() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        XCTAssertTrue(app.buttons["openDemo"].waitForExistence(timeout: 6))
        app.buttons["openDemo"].tap()
        let profile = app.buttons["demoMenu"]
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        let settings = app.buttons["overviewSettings"]
        let bell = app.buttons["overviewAlerts"]
        XCTAssertTrue(settings.isHittable && bell.isHittable && profile.isHittable)
        XCTAssertLessThanOrEqual(profile.frame.maxX, bell.frame.minX)
        XCTAssertGreaterThanOrEqual(bell.frame.width, 44)
        XCTAssertGreaterThanOrEqual(settings.frame.width, 44)
        if app.frame.width >= 375 {
            // At standard text size the name and subtitle should fit on two lines.
            XCTAssertLessThanOrEqual(profile.frame.height, 62)
        }
    }

    func testFiveTabsKeepIndependentDetailsAndDiscardThemOnProfileChange() {
        let app = start("en", "en_US", "Open demo")
        let tabs = app.tabBars.buttons
        XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.label), ["Overview", "Storage", "Containers", "VMs", "Manage"])
        tabs["Containers"].tap()
        XCTAssertTrue(app.staticTexts["7 of 8 running"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["vm-vm:1"].exists)
        app.buttons["container-immich"].tap()
        XCTAssertTrue(app.navigationBars["immich"].waitForExistence(timeout: 4))
        tabs["VMs"].tap()
        XCTAssertTrue(app.staticTexts["1 of 2 running"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["container-immich"].exists)
        capture("VMs-en")
        app.buttons["vm-vm:1"].tap()
        XCTAssertTrue(app.navigationBars["Windows 11"].waitForExistence(timeout: 4))
        let status = app.descendants(matching: .any)["vmStatus"]
        XCTAssertEqual(status.label, "Status")
        XCTAssertEqual(status.value as? String, "Off")
        capture("VMDetail-en")
        tabs["Containers"].tap()
        XCTAssertTrue(app.navigationBars["immich"].waitForExistence(timeout: 4))
        tabs["VMs"].tap()
        XCTAssertTrue(app.navigationBars["Windows 11"].waitForExistence(timeout: 4))
        tabs["Manage"].tap()
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 5))
        XCTAssertTrue(tabs["Overview"].isSelected)
        for tab in ["Containers", "VMs", "Manage"] {
            tabs[tab].tap()
            XCTAssertTrue(app.staticTexts["This profile lacks the required read permissions."].waitForExistence(timeout: 4))
            XCTAssertFalse(app.navigationBars["Windows 11"].exists)
            XCTAssertFalse(app.navigationBars["immich"].exists)
            XCTAssertFalse(app.buttons["container-immich"].exists)
            XCTAssertFalse(app.buttons["vm-vm:1"].exists)
            XCTAssertFalse(app.buttons["sampleFiles"].exists)
            XCTAssertFalse(app.buttons["managePractice"].exists)
            XCTAssertFalse(app.buttons["manageShares"].exists)
            XCTAssertFalse(app.buttons["managePlugin"].exists)
        }
        capture("Restricted-en")
    }

    func testManageRoutesStayLocalAndCancelOnBackground() {
        let app = start("de", "de_DE", "Demo öffnen")
        let tabs = app.tabBars.buttons
        XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.label), ["Übersicht", "Speicher", "Container", "VMs", "Verwaltung"])
        tabs["Verwaltung"].tap()
        func open(_ id: String) {
            let item = app.buttons[id]
            for _ in 0..<3 where !item.isHittable { app.swipeUp() }
            XCTAssertTrue(item.isHittable, id)
            item.tap()
        }
        XCTAssertTrue(app.staticTexts["Alles auf Demo-Tower"].waitForExistence(timeout: 5))
        capture("Manage-de")
        open("manageShares")
        app.buttons["share-s3"].tap()
        XCTAssertTrue(app.navigationBars["media"].waitForExistence(timeout: 4))
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        open("sampleFiles")
        app.buttons["file-Notes.txt"].tap()
        app.buttons["copySample"].tap()
        XCTAssertTrue(app.buttons["cancelSample"].waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["sampleFiles"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        open("sampleFiles")
        XCTAssertTrue(app.buttons["file-Notes.txt"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["file-Notes (2).txt"].exists)
        app.buttons["closeFiles"].tap()
        open("managePractice")
        XCTAssertTrue(app.buttons["practice-close"].waitForExistence(timeout: 4))
        app.buttons["practice-close"].tap()
        open("manageSettings")
        XCTAssertTrue(app.navigationBars["Einstellungen"].waitForExistence(timeout: 4))
        app.buttons["done"].tap()
        open("manageVMs")
        XCTAssertTrue(tabs["VMs"].wait(for: \.isSelected, toEqual: true, timeout: 4))
        XCTAssertTrue(app.buttons["vm-vm:0"].exists)
    }

    func testAlertSheetRestartsUnreadAfterAnInterruptedDetail() {
        let app = start("en", "en_US", "Open demo")
        app.buttons["overviewAlerts"].tap()
        XCTAssertTrue(app.buttons["closeAlerts"].waitForExistence(timeout: 4))
        app.buttons["Archive"].tap()
        app.buttons["notice-n3"].tap()
        XCTAssertTrue(app.staticTexts["noticeBody"].waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["overviewAlerts"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.staticTexts["noticeBody"].exists)
        app.buttons["overviewAlerts"].tap()
        XCTAssertTrue(app.buttons["notice-n1"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["notice-n3"].exists)
        app.buttons["closeAlerts"].tap()
        XCTAssertTrue(app.buttons["viewStorage"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testManageReopensFreshRootsAndPlugin() {
        let app = start("en", "en_US", "Open demo")
        let tabs = app.tabBars.buttons
        let paths = [("Containers", "container-immich", "immich", "manageContainers"),
                     ("VMs", "vm-vm:1", "Windows 11", "manageVMs"),
                     ("Storage", "drive-disk3", "disk3", "manageStorage")]
        for (tab, row, detail, action) in paths {
            tabs[tab].tap()
            XCTAssertTrue(app.buttons[row].waitForExistence(timeout: 4))
            app.buttons[row].tap()
            XCTAssertTrue(app.navigationBars[detail].waitForExistence(timeout: 4))
            tabs["Manage"].tap()
            let shortcut = app.buttons[action]
            if !shortcut.isHittable { app.swipeUp() }
            XCTAssertTrue(shortcut.isHittable, action)
            shortcut.tap()
            XCTAssertTrue(app.buttons[row].waitForExistence(timeout: 4))
            XCTAssertTrue(tabs[tab].isSelected)
            XCTAssertFalse(app.navigationBars[detail].exists)
        }
        tabs["Manage"].tap()
        let plugin = app.buttons["managePlugin"]
        if !plugin.isHittable { app.swipeUp() }
        plugin.tap()
        XCTAssertTrue(app.staticTexts["Intel UHD Graphics 770"].waitForExistence(timeout: 4))
        app.buttons["Close"].tap()
        XCTAssertTrue(tabs["Manage"].isSelected)
    }

    private func tapSetting(_ id: String, in app: XCUIApplication) {
        let button = app.buttons[id]
        for _ in 0..<3 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable, id)
        button.tap()
    }

    private func flipSwitch(_ id: String, in app: XCUIApplication) {
        let toggle = app.switches[id].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
    }

    func testSettingsLocalCreditsPrivacyAndPlugin() {
        let app = start("de", "de_DE", "Demo öffnen")
        app.buttons["overviewSettings"].tap()
        XCTAssertTrue(app.navigationBars["Einstellungen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sicherheit"].exists)
        XCTAssertTrue(app.staticTexts["Demo-Tower"].exists)
        capture("Settings-de")
        tapSetting("settingsPlugin", in: app)
        XCTAssertTrue(app.staticTexts["Intel UHD Graphics 770"].waitForExistence(timeout: 4))
        app.buttons["closePlugin"].tap()
        tapSetting("settingsPrivacy", in: app)
        XCTAssertTrue(app.staticTexts["privacyOffline"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.links.firstMatch.exists)
        app.navigationBars.buttons.firstMatch.tap()
        let version = app.descendants(matching: .any)["appVersion"]
        XCTAssertTrue(version.waitForExistence(timeout: 4))
        XCTAssertTrue(version.isHittable)
        XCTAssertEqual(version.label, "Version")
        XCTAssertEqual(version.value as? String, "Raidboard 0.1.0 (4)")
        capture("About-de")
        tapSetting("settingsCredits", in: app)
        XCTAssertTrue(app.staticTexts["Raidboard · © 2026 Philipp Niebler"].waitForExistence(timeout: 5))
        for id in ["licenseGPL", "licenseTerms"] {
            app.buttons[id].tap()
            XCTAssertTrue(app.staticTexts["legalStart"].waitForExistence(timeout: 4))
            XCTAssertFalse(app.links.firstMatch.exists)
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    func testSettingsResetCancelAndLockStayBoundToProfile() {
        let app = start("en", "en_US", "Open demo")
        app.buttons["overviewSettings"].tap()
        XCTAssertTrue(app.buttons["overviewLayout"].waitForExistence(timeout: 5))
        tapSetting("overviewLayout", in: app)
        flipSwitch("show-cpu", in: app)
        app.buttons["resetLayout"].tap()
        XCTAssertTrue(app.buttons["cancelReset"].waitForExistence(timeout: 4))
        app.buttons["cancelReset"].tap()
        XCTAssertEqual(app.switches["show-cpu"].firstMatch.value as? String, "0")
        app.buttons["resetLayout"].tap()
        XCTAssertTrue(app.buttons["confirmReset"].waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["demoMenu"].wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["confirmReset"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["metric-cpu"].exists)
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 5))
        app.buttons["overviewSettings"].tap()
        XCTAssertTrue(app.staticTexts["Demo-Studio"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["settingsPlugin"].exists)
        tapSetting("overviewLayout", in: app)
        XCTAssertEqual(app.switches["show-cpu"].firstMatch.value as? String, "1")
        app.buttons["done"].tap()
        app.buttons["demoMenu"].tap()
        app.buttons["switch-tower"].tap()
        XCTAssertTrue(app.staticTexts["23 TB"].waitForExistence(timeout: 4))
        app.buttons["overviewSettings"].tap()
        tapSetting("overviewLayout", in: app)
        XCTAssertEqual(app.switches["show-cpu"].firstMatch.value as? String, "0")
        app.buttons["resetLayout"].tap()
        app.buttons["confirmReset"].tap()
        app.buttons["done"].tap()
        app.buttons["overviewSettings"].tap()
        app.buttons["settingsLock"].tap()
        app.buttons["cancelLock"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].exists)
        app.buttons["settingsLock"].tap()
        app.buttons["confirmLock"].tap()
        assertLocked(app)
        acceptSample(app)
        XCTAssertFalse(app.buttons["confirmLock"].exists)
        XCTAssertTrue(app.buttons["warning-disk3"].exists)
    }

    func testTabVisibilityKeepsSelectionAndStorageShortcutAcrossRestart() {
        let app = start("es", "es_ES", "Abrir demo")
        let tabs = app.tabBars.buttons
        tabs["Gestión"].tap()
        tapSetting("manageSettings", in: app)
        XCTAssertTrue(app.buttons["tabVisibility"].waitForExistence(timeout: 5))
        tapSetting("tabVisibility", in: app)
        XCTAssertFalse(app.switches["tab-overview"].firstMatch.exists)
        for id in ["storage", "containers", "machines", "manage"] { flipSwitch("tab-" + id, in: app) }
        capture("Tabs-es")
        app.buttons["done"].tap()
        XCTAssertTrue(tabs["Gestión"].isSelected)
        XCTAssertFalse(tabs["VM"].exists)
        tabs["Resumen"].tap()
        XCTAssertFalse(tabs["Gestión"].exists)
        app.terminate()
        app.launch()
        app.buttons["openDemo"].tap()
        XCTAssertTrue(app.buttons["viewStorage"].waitForExistence(timeout: 6))
        XCTAssertFalse(tabs["Discos"].exists)
        XCTAssertFalse(tabs["Contenedores"].exists)
        app.buttons["viewStorage"].tap()
        XCTAssertTrue(app.buttons["drive-disk3"].waitForExistence(timeout: 5))
        XCTAssertTrue(tabs["Discos"].isSelected)
        tabs["Resumen"].tap()
        app.buttons["overviewSettings"].tap()
        tapSetting("tabVisibility", in: app)
        app.buttons["restoreTabs"].tap()
        app.buttons["done"].tap()
        XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.label), ["Resumen", "Discos", "Contenedores", "VM", "Gestión"])
    }
}
