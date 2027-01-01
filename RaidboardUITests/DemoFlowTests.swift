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
        XCTAssertTrue(app.buttons["drive-cache"].label.contains("360 GB frei"), app.buttons["drive-cache"].label)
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

    func testForecastLinksRespectAreaAndProfile() {
        let app = start("en", "en_US", "Open demo")
        let array = app.staticTexts["forecast-array"]
        let cache = app.staticTexts["forecast-cache"]
        for _ in 0..<3 where !app.buttons["openForecast-cache"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["openForecast-cache"].isHittable)
        capture("ForecastOverview-en")
        app.buttons["openForecast-cache"].tap()
        XCTAssertTrue(app.buttons["storagePools"].isSelected)
        XCTAssertTrue(cache.waitForExistence(timeout: 4))
        XCTAssertLessThan(cache.frame.maxY, app.tabBars.firstMatch.frame.minY)
        XCTAssertTrue(cache.label.contains("3 weeks"))
        XCTAssertTrue(cache.label.contains("82%"))
        XCTAssertFalse(array.exists)
        capture("ForecastPool-en")
        app.buttons["storageShares"].tap()
        XCTAssertFalse(cache.exists)
        XCTAssertFalse(array.exists)
        app.tabBars.buttons["Overview"].tap()
        tapSetting("openForecast-array", in: app)
        XCTAssertTrue(app.buttons["storageArray"].isSelected)
        XCTAssertTrue(array.isHittable)
        XCTAssertLessThan(array.frame.maxY, app.tabBars.firstMatch.frame.minY)
        XCTAssertTrue(array.label.contains("3 months"))
        XCTAssertTrue(array.label.contains("62%"))
        XCTAssertFalse(cache.exists)
        capture("ForecastArray-en")
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["openForecast-cache"].exists)
        XCTAssertFalse(app.buttons["openForecast-array"].exists)
        app.tabBars.buttons["Storage"].tap()
        XCTAssertTrue(app.buttons["drive-ssd1"].waitForExistence(timeout: 5))
        XCTAssertFalse(array.exists)
        app.buttons["storagePools"].tap()
        XCTAssertFalse(cache.exists)
    }

    func testForecastLabelsInGermanAndSpanish() {
        for (language, locale, open, duration) in [
            ("de", "de_DE", "Demo öffnen", "3 Wochen"),
            ("es", "es_ES", "Abrir demo", "3 semanas")
        ] {
            let app = start(language, locale, open)
            tapSetting("openForecast-cache", in: app)
            let forecast = app.staticTexts["forecast-cache"]
            XCTAssertTrue(forecast.waitForExistence(timeout: 4))
            XCTAssertTrue(forecast.label.contains(duration))
            capture("ForecastPool-" + language)
            app.terminate()
        }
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
        XCTAssertTrue(app.images["updateCheckArrow"].waitForExistence(timeout: 3))
        capture("UpdateArrow-de")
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

    #if targetEnvironment(simulator)
    private func revealParity(_ app: XCUIApplication) {
        let row = app.staticTexts["parityPhase"]
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        app.swipeUp()
        XCTAssertTrue(row.isHittable)
    }

    func testRunningParityPausesThenFailsWithoutRetainingSpeed() {
        let app = savedDashboardNetwork("parity")
        app.buttons["viewStorage"].tap()
        revealParity(app)
        let phase = app.staticTexts["parityPhase"]
        let speed = app.staticTexts["paritySpeed"]
        let progress = app.staticTexts["parityPercent"]
        XCTAssertEqual(phase.label, "Running")
        XCTAssertEqual(progress.label, "37%")
        XCTAssertEqual(speed.label, "138.9 MB/s")
        XCTAssertEqual(app.staticTexts["parityMode"].label, "Check only")
        XCTAssertFalse(app.staticTexts["parityDate"].exists)
        XCTAssertFalse(app.buttons["Pause"].exists)
        capture("ParityRunning-en")
        startDetailUpdates(app)
        XCTAssertTrue(phase.wait(for: \.label, toEqual: "Paused", timeout: 5))
        XCTAssertEqual(progress.label, "48%")
        XCTAssertEqual(app.staticTexts["parityMode"].label, "Check and correct")
        XCTAssertFalse(speed.exists)
        XCTAssertFalse(app.buttons["Resume"].exists)
        app.swipeUp()
        capture("ParityPaused-en")
        app.buttons["serverRefresh"].tap()
        XCTAssertTrue(phase.wait(for: \.label, toEqual: "Failed", timeout: 6))
        XCTAssertFalse(progress.exists)
        XCTAssertFalse(speed.exists)
        XCTAssertFalse(app.staticTexts["parityMode"].exists)
        XCTAssertTrue(app.staticTexts["parityDate"].label.contains("2026"))
        XCTAssertTrue(app.descendants(matching: .any)["parityErrors"].exists)
        capture("ParityFailed-en")
        app.buttons["stopServerUpdates"].tap()
        app.buttons["serverDifferent"].tap()
        enterTarget("lab", in: app)
        loadLocalServer(app)
        XCTAssertTrue(app.buttons["viewStorage"].waitForExistence(timeout: 5))
        app.buttons["viewStorage"].tap()
        XCTAssertTrue(app.buttons["storageArray"].waitForExistence(timeout: 5))
        XCTAssertFalse(phase.exists)
        XCTAssertFalse(progress.exists)
        XCTAssertFalse(app.staticTexts["parityDate"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["parityErrors"].exists)
    }

    func testUnavailableRefreshHidesActiveParityFigures() {
        let app = savedDashboardNetwork("oldcheck")
        app.buttons["viewStorage"].tap()
        revealParity(app)
        XCTAssertTrue(app.staticTexts["parityPercent"].exists)
        startDetailUpdates(app)
        XCTAssertTrue(app.staticTexts["serverStale"].waitForExistence(timeout: 4))
        app.buttons["stopServerUpdates"].tap()
        XCTAssertFalse(app.staticTexts["parityPercent"].exists)
        XCTAssertFalse(app.staticTexts["paritySpeed"].exists)
        XCTAssertFalse(app.staticTexts["parityMode"].exists)
        XCTAssertEqual(app.staticTexts["parityPhase"].label, "Unavailable")
        capture("ParityStale-en")
    }

    func testParitySpeedAndModeInGermanAndSpanish() {
        for (language, phase, mode) in [("de", "Läuft", "Nur prüfen"), ("es", "En ejecución", "Solo comprobar")] {
            let app = startLocalServer(language)
            enterTarget("parity", in: app)
            loadLocalServer(app)
            XCTAssertTrue(app.buttons["viewStorage"].waitForExistence(timeout: 5))
            app.buttons["viewStorage"].tap()
            revealParity(app)
            XCTAssertEqual(app.staticTexts["parityPhase"].label, phase)
            XCTAssertEqual(app.staticTexts["paritySpeed"].label, "138,9 MB/s")
            XCTAssertEqual(app.staticTexts["parityMode"].label, mode)
            XCTAssertFalse(app.buttons["parity-history"].exists)
            capture("ParityRunning-" + language)
            app.terminate()
        }
    }

    #endif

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
        XCTAssertEqual(app.staticTexts["parityPhase"].label, "Completed")
        XCTAssertTrue(app.staticTexts["parityDate"].label.contains("2026"))
        XCTAssertFalse(app.staticTexts["parityPercent"].exists)
        capture("ParityCompleted-en")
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

    private func confirmNewFolder(_ app: XCUIApplication, field: XCUIElement) {
        let dialog = app.alerts.firstMatch
        XCTAssertEqual(field.value as? String, "Trips")
        // The alert moves as the software keyboard appears. Submit the
        // field first, then tap Create only if Return did not submit it.
        field.typeText("\n")
        if dialog.waitForNonExistence(timeout: 1) { return }
        let create = app.alerts["New folder"].buttons["Create"]
        XCTAssertTrue(create.wait(for: \.isHittable, toEqual: true, timeout: 4))
        create.tap()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 4))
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
        confirmNewFolder(app, field: field)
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
        confirmNewFolder(app, field: field)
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

    #if targetEnvironment(simulator)
    private func startLocalServer(_ language: String = "en", namespace: UUID = UUID(), live: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        let locale = language == "de" ? "de_DE" : (language == "es" ? "es_ES" : "en_US")
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-RBOfflineServer"]
        if !live { app.launchArguments += ["-RBManualSession"] }
        app.launchEnvironment["RBTestProfiles"] = namespace.uuidString
        app.launch()
        XCTAssertTrue(app.buttons["openServer"].waitForExistence(timeout: 6))
        capture("ServerStart-" + language)
        app.buttons["openServer"].tap()
        // Stop before entering any text unless the offline-only path is active.
        XCTAssertTrue(app.staticTexts["localServerStub"].waitForExistence(timeout: 5))
        return app
    }

    private func reviewTarget(_ host: String, in app: XCUIApplication) {
        let field = app.textFields["serverAddress"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://\(host).invalid\n")
        app.buttons["serverNext"].tap()
        XCTAssertTrue(app.staticTexts["serverTarget"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["serverTarget"].label, "https://\(host).invalid/graphql")
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
    }

    private func enterTarget(_ host: String, in app: XCUIApplication) {
        reviewTarget(host, in: app)
        app.buttons["serverProbe"].tap()
        XCTAssertTrue(app.secureTextFields["serverKey"].waitForExistence(timeout: 5))
    }

    /// After submitting the secure field a compact screen can still be
    /// scrolling. An implicit scroll by tap() may consume the only tap.
    private func changeNetworkAfterKeyEntry(in app: XCUIApplication,
                                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(app.buttons["serverRead"].isEnabled, file: file, line: line)
        let button = app.buttons["simulatePathChange"]
        let bar = app.navigationBars.firstMatch
        let top = bar.exists ? bar.frame.maxY : app.frame.minY
        if !button.isHittable || button.frame.minY < top {
            app.swipeDown()
        }
        guard button.wait(for: \.isHittable, toEqual: true, timeout: 5),
              button.frame.minY >= top, app.frame.contains(button.frame) else {
            XCTFail("Network change control outside the visible list", file: file, line: line)
            return
        }
        button.tap()
    }

    func testServerKeyIsHiddenUntilVerifiedAndClearedOnNetworkChange() {
        let app = startLocalServer("de")
        reviewTarget("lab", in: app)
        capture("Preflight-de")
        app.buttons["serverProbe"].tap()
        let field = app.secureTextFields["serverKey"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["serverTrusted"].exists)
        field.tap()
        field.typeText("synthetic\n")
        changeNetworkAfterKeyEntry(in: app)
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 4))
        XCTAssertFalse(field.exists)
        XCTAssertFalse(app.buttons["serverRead"].exists)
        capture("PathChange-de")
        app.buttons["serverProbe"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
    }

    func testServerCertificateRequiresExplicitReviewAndChangeBlocksRead() {
        let app = startLocalServer()
        reviewTarget("private", in: app)
        app.buttons["serverProbe"].tap()
        let accept = app.buttons["serverTrust"]
        XCTAssertTrue(accept.waitForExistence(timeout: 4))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(accept.isEnabled)
        XCTAssertTrue(app.staticTexts["serverFingerprint"].label.contains("E9:"))
        capture("Certificate-en")
        app.buttons["serverCompared"].tap()
        accept.tap()
        XCTAssertTrue(app.secureTextFields["serverKey"].waitForExistence(timeout: 4))
        loadLocalServer(app)
        XCTAssertTrue(app.staticTexts["serverChanged"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(app.buttons["serverTrust"].exists)
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        capture("Replaced-en")
    }

    func testCertificateDurationAndIssuerHaveSeparateLocalizedFailures() {
        for (language, issuer) in [("de", "Zertifikatskette"), ("en", "certificate chain"), ("es", "cadena de certificados")] {
            let app = startLocalServer(language)
            for host in ["policy", "issuer"] {
                reviewTarget(host, in: app)
                app.buttons["serverProbe"].tap()
                let failure = app.staticTexts["serverFailure"]
                XCTAssertTrue(failure.waitForExistence(timeout: 5))
                XCTAssertEqual(failure.label.contains("67901"), host == "policy", language)
                XCTAssertFalse(failure.label.contains("HTTPS + SHA-256"), language)
                XCTAssertEqual(failure.label.contains(issuer), host == "issuer", language)
                XCTAssertFalse(failure.label.contains(".invalid"))
                XCTAssertFalse(app.buttons["serverTrust"].exists)
                XCTAssertFalse(app.buttons["serverLogin"].exists)
                XCTAssertFalse(app.buttons["lanProbe"].exists)
                XCTAssertFalse(app.secureTextFields["serverKey"].exists)
                capture((host == "policy" ? "Period-" : "Issuer-") + language)
                app.buttons["serverDifferent"].tap()
            }
            app.terminate()
        }
    }

    func testServerProbeCannotOpenKeyForInvalidOrInterruptedTarget() {
        let app = startLocalServer()
        for host in ["redirect", "mismatch", "unresolved", "policy", "html", "delayed"] {
            reviewTarget(host, in: app)
            app.buttons["serverProbe"].tap()
            if host == "delayed" {
                XCTAssertTrue(app.buttons["serverCancel"].waitForExistence(timeout: 4))
                app.buttons["serverCancel"].tap()
            } else {
                let failure = app.staticTexts["serverFailure"]
                XCTAssertTrue(failure.waitForExistence(timeout: 4))
                if host == "mismatch" { XCTAssertTrue(failure.label.contains("does not match")) }
                if host == "unresolved" { XCTAssertTrue(failure.label.contains("resolve")) }
                if host == "policy" {
                    XCTAssertTrue(failure.label.contains("long validity period"))
                    XCTAssertTrue(failure.label.contains("local IP and port"))
                    capture("CertificatePolicy-en")
                }
            }
            XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 4))
            XCTAssertFalse(app.secureTextFields["serverKey"].exists)
            XCTAssertFalse(app.buttons["serverTrust"].exists)
            app.buttons["serverDifferent"].tap()
        }
        enterTarget("lab", in: app)
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
    }

    private func loadLocalServer(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["localServerStub"].exists)
        let field = app.secureTextFields["serverKey"]
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
        field.tap()
        field.typeText("synthetic\n")
        XCTAssertTrue(app.buttons["serverRead"].isEnabled)
        app.buttons["serverRead"].tap()
    }

    func testHTTPSControlRequestCanBeDeclinedBeforeOpeningSignIn() {
        let app = startLocalServer("de", live: true)
        reviewTarget("lab", in: app)
        let toggle = app.switches["allowControl"].firstMatch
        XCTAssertFalse(toggle.exists)
        app.buttons["serverProbe"].tap()
        guard toggle.waitForExistence(timeout: 5) else { XCTFail("Missing scope choice"); return }
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.buttons["serverLogin"].tap()
        XCTAssertTrue(app.buttons["cancelLogin"].waitForExistence(timeout: 5))
        app.buttons["cancelLogin"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertFalse(app.buttons["connectServer"].isEnabled)
    }

    func testChangedCertificateOnActiveRelaunchInterruptsAutomaticReadUntilReenrollment() {
        let app = startLocalServer(live: true)
        enterTarget("rotate", in: app)
        let field = app.secureTextFields["serverKey"]
        field.tap()
        field.typeText("synthetic\n")
        app.buttons["connectServer"].tap()
        guard app.staticTexts["serverName"].waitForExistence(timeout: 7) else { XCTFail(); return }
        app.terminate()
        app.launchArguments += ["-RBChangedLeaf"]
        app.launch()
        guard app.staticTexts["previousFingerprint"].waitForExistence(timeout: 7) else { XCTFail(); return }
        XCTAssertFalse(app.staticTexts["lastReadFree"].exists)
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        XCTAssertFalse(app.buttons["readSaved"].exists)
        XCTAssertFalse(field.exists)
        tapSetting("serverCompared", in: app)
        tapSetting("serverTrust", in: app)
        guard field.waitForExistence(timeout: 5) else { XCTFail(); return }
        field.tap()
        field.typeText("renewed-test\n")
        tapSetting("connectServer", in: app)
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 7))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["serverChanged"].exists)
    }

    func testProfileSwitchAndDemoReturnKeepTheChosenServerAcrossRestart() {
        let app = startLocalServer(live: true)
        let switcher = app.buttons["serverSwitcher"]
        let name = app.staticTexts["serverName"]
        for host in ["lab", "dashboard"] {
            enterTarget(host, in: app)
            app.buttons["serverLogin"].tap()
            app.buttons["offlineGrant"].tap()
            guard name.waitForExistence(timeout: 8) else { XCTFail(); return }
            if host == "lab" {
                switcher.tap()
                app.buttons["addServer"].tap()
            }
        }
        let other = name.label
        XCTAssertNotEqual(other, "Test Lab")
        switcher.tap()
        let servers = app.buttons.matching(identifier: "switchProfile")
        guard servers.element(boundBy: 1).waitForExistence(timeout: 5) else { XCTFail(); return }
        XCTAssertEqual(servers.count, 2)
        guard let lab = servers.allElementsBoundByIndex.first(where: { $0.label.contains("Test Lab") }) else { XCTFail(); return }
        lab.tap()
        XCTAssertTrue(name.wait(for: \.label, toEqual: "Test Lab", timeout: 7))
        switcher.tap()
        app.buttons["selectDemo"].tap()
        guard app.buttons["demoMenu"].waitForExistence(timeout: 6) else { XCTFail(); return }
        app.buttons["demoMenu"].tap()
        guard app.buttons["closeDemo"].waitForExistence(timeout: 6) else { XCTFail(); return }
        app.buttons["closeDemo"].tap()
        XCTAssertTrue(name.wait(for: \.label, toEqual: "Test Lab", timeout: 7))
        app.terminate()
        app.launch()
        XCTAssertTrue(name.waitForExistence(timeout: 7))
        XCTAssertEqual(name.label, "Test Lab")
        switcher.tap()
        app.buttons["serverSettings"].tap()
        guard app.buttons["requestControl"].waitForExistence(timeout: 6) else { XCTFail(); return }
        app.buttons["requestControl"].tap()
        XCTAssertTrue(app.buttons["serverLogin"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["serverTarget"].label, "https://lab.invalid/graphql")
    }

    func testAddingTheSameAddressKeepsOneServerAndViewOnlyPersists() {
        let app = startLocalServer(live: true)
        let switcher = app.buttons["serverSwitcher"]
        for pass in 0..<2 {
            enterTarget("lab", in: app)
            app.buttons["serverLogin"].tap()
            guard app.buttons["offlineGrant"].waitForExistence(timeout: 5) else { XCTFail(); return }
            app.buttons["offlineGrant"].tap()
            guard switcher.waitForExistence(timeout: 8) else { XCTFail("No active dashboard"); return }
            switcher.tap()
            XCTAssertTrue(app.buttons["switchProfile"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons.matching(identifier: "switchProfile").count, 1)
            if pass == 0 { app.buttons["addServer"].tap() }
        }
        app.buttons["serverSettings"].tap()
        let toggle = app.switches["viewOnly"].firstMatch
        guard toggle.waitForExistence(timeout: 4) else { XCTFail(); return }
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.terminate()
        app.launch()
        guard switcher.waitForExistence(timeout: 8) else { XCTFail(); return }
        switcher.tap()
        app.buttons["serverSettings"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
    }

    func testManualKeyStartsPollingAndReturnsFromBackgroundWithoutASecondLogin() {
        let app = startLocalServer(live: true)
        enterTarget("lab", in: app)
        let field = app.secureTextFields["serverKey"]
        field.tap()
        field.typeText("synthetic\n")
        guard app.buttons["connectServer"].waitForExistence(timeout: 4) else { XCTFail(); return }
        app.buttons["connectServer"].tap()
        for pass in 0..<2 {
            guard app.buttons["serverSwitcher"].waitForExistence(timeout: 8) else { XCTFail(); return }
            XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 8))
            XCTAssertEqual(app.staticTexts["serverName"].label, "Test Lab")
            XCTAssertFalse(app.buttons["startServerUpdates"].exists)
            XCTAssertFalse(app.buttons["serverClose"].exists)
            XCTAssertFalse(field.exists)
            if pass == 0 {
                XCUIDevice.shared.press(.home)
                app.activate()
            }
        }
    }

    func testSuccessfulApprovalBecomesTheActiveDashboardAndRestoresWithoutTapping() {
        let app = startLocalServer(live: true)
        enterTarget("lab", in: app)
        app.buttons["serverLogin"].tap()
        guard app.buttons["offlineGrant"].waitForExistence(timeout: 5) else { XCTFail(); return }
        app.buttons["offlineGrant"].tap()
        let switcher = app.buttons["serverSwitcher"]
        guard switcher.waitForExistence(timeout: 8) else { XCTFail("No active server after approval"); return }
        XCTAssertFalse(app.buttons["serverRead"].exists)
        XCTAssertFalse(app.buttons["saveServer"].exists)
        XCTAssertFalse(app.buttons["serverClose"].exists)
        XCTAssertFalse(app.buttons["openServer"].exists)
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 4))
        app.terminate()
        app.launch()
        XCTAssertTrue(switcher.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["openServer"].exists)
        XCTAssertFalse(app.buttons["readSaved"].exists)
        switcher.tap()
        XCTAssertTrue(app.buttons["addServer"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["selectDemo"].exists)
        XCTAssertTrue(app.buttons["serverSettings"].exists)
    }

    func testLoginTitleHasOnlyOriginAndNeverDisplaysCallbackOrState() {
        let app = startLocalServer()
        enterTarget("lab", in: app)
        app.buttons["serverLogin"].tap()
        guard app.buttons["offlineGrant"].waitForExistence(timeout: 4) else { XCTFail(); return }
        let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
        XCTAssertFalse(labels.contains { $0.contains("redirect_uri=") || $0.contains("state=") })
        XCTAssertTrue(labels.contains("https://lab.invalid"))
        capture("LoginOrigin-en")
        app.buttons["cancelLogin"].tap()
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
    }

    func testHomeLoginInterruptionShowsPathStageWithoutCredentials() {
        let app = startLocalServer("de")
        app.terminate()
        app.launchArguments += ["-RBHomePathLoss"]
        app.launch()
        app.buttons["openServer"].tap()
        app.buttons["findServer"].tap()
        app.buttons["suggestServer"].tap()
        app.buttons["serverTrust"].tap()
        app.buttons["serverLogin"].tap()
        guard app.staticTexts["connectionStage"].waitForExistence(timeout: 5) else {
            XCTFail("No diagnostic after login path loss"); return
        }
        let status = app.staticTexts["connectionStage"].label
        XCTAssertTrue(status.contains("PATH-LOGIN"))
        XCTAssertFalse(status.contains("synthetic"))
        XCTAssertFalse(status.contains("192.168"))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        capture("LoginInterrupted-de")
        app.buttons["serverDifferent"].tap()
        XCTAssertFalse(app.staticTexts["connectionStage"].exists)
    }

    func testReferenceWebFailureIsDistinctFromNetworkChangeAndOnlyShowsStatusCode() {
        let app = startLocalServer()
        app.terminate()
        app.launchArguments += ["-RBHomeWebLoss"]
        app.launch()
        app.buttons["openServer"].tap()
        app.buttons["findServer"].tap()
        app.buttons["suggestServer"].tap()
        app.buttons["serverTrust"].tap()
        app.buttons["serverLogin"].tap()
        let status = app.staticTexts["connectionStage"]
        guard status.waitForExistence(timeout: 5) else { XCTFail("Missing web diagnosis"); return }
        XCTAssertTrue(status.label.contains("WEB-ATS"))
        XCTAssertTrue(status.label.contains("-1022"))
        XCTAssertFalse(status.label.contains("synthetic"))
        XCTAssertFalse(status.label.contains("192.168"))
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
        capture("WebFailure-en")
    }

    func testDiscoveryChoosesCheckedLiteralAndOpensTrustWithoutManualDigest() {
        let app = startLocalServer("de")
        XCTAssertFalse(app.buttons["chooseHTTP"].exists)
        XCTAssertFalse(app.buttons["choosePinned"].exists)
        let find = app.buttons["findServer"]
        find.tap()
        let suggestion = app.buttons["suggestServer"]
        guard suggestion.waitForExistence(timeout: 5) else { XCTFail("No validated address"); return }
        XCTAssertEqual(app.buttons.matching(identifier: "suggestServer").count, 1)
        XCTAssertTrue(app.buttons["suggestHTTP"].exists)
        XCTAssertTrue(suggestion.label.contains("https://192.168.10.12:5443"))
        XCTAssertFalse(suggestion.label.contains("240"))
        capture("Discovery-de")
        app.buttons["stopDiscovery"].tap()
        XCTAssertTrue(find.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["serverNext"].isEnabled)
        find.tap()
        suggestion.tap()
        let trust = app.buttons["serverTrust"]
        guard trust.waitForExistence(timeout: 5) else { XCTFail("Missing local trust"); return }
        XCTAssertTrue(trust.isEnabled)
        XCTAssertFalse(app.textFields["lanDigest"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(app.staticTexts["serverFingerprint"].exists)
        capture("HomeTrust-de")
        trust.tap()
        XCTAssertTrue(app.secureTextFields["serverKey"].waitForExistence(timeout: 5))
        loadLocalServer(app)
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 5))
        capture("HomeRead-de")
    }

    func testDeniedDiscoveryCanRetryWithoutCredentialsOrOldSuggestions() {
        let app = startLocalServer()
        app.terminate()
        app.launchArguments += ["-RBDenyDiscoveryOnce"]
        app.launch()
        app.buttons["openServer"].tap()
        app.buttons["findServer"].tap()
        guard app.staticTexts["discoveryDenied"].waitForExistence(timeout: 3) else {
            XCTFail("Missing Local Network advice"); return
        }
        XCTAssertFalse(app.buttons["suggestServer"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        capture("DiscoveryDenied-en")
        app.buttons["retryDiscovery"].tap()
        XCTAssertTrue(app.buttons["suggestServer"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["discoveryDenied"].exists)
        app.buttons["stopDiscovery"].tap()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 4))
    }

    func testServerAccountApprovalAndCancellationStayInVerifiedSession() {
        let app = startLocalServer("de")
        reviewTarget("lab", in: app)
        let login = app.buttons["serverLogin"]
        XCTAssertFalse(login.exists)
        app.buttons["serverProbe"].tap()
        XCTAssertTrue(login.waitForExistence(timeout: 4))
        capture("Login-de")
        login.tap()
        XCTAssertTrue(app.buttons["offlineGrant"].waitForExistence(timeout: 4))
        app.buttons["cancelLogin"].tap()
        XCTAssertTrue(login.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
        login.tap()
        app.buttons["offlineGrant"].tap()
        XCTAssertTrue(app.buttons["serverRead"].wait(for: \.isEnabled, toEqual: true, timeout: 4))
        app.buttons["serverRead"].tap()
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 5))
    }

    func testBackgroundDismissesUnraidApprovalAndRemovesTrust() {
        let app = startLocalServer()
        enterTarget("lab", in: app)
        app.buttons["serverLogin"].tap()
        XCTAssertTrue(app.buttons["offlineGrant"].waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["offlineGrant"].exists)
        XCTAssertFalse(app.buttons["serverLogin"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
    }

    func testSavedServerRequiresFreshProbeSurvivesRestartAndDeletesLocally() {
        let namespace = UUID()
        let app = startLocalServer("de", namespace: namespace)
        enterTarget("lab", in: app)
        let key = app.secureTextFields["serverKey"]
        key.tap()
        key.typeText("synthetic\n")
        tapSetting("saveServer", in: app)
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.typeText("Werkstatt")
        capture("SaveProfile-de")
        app.alerts.buttons["Speichern"].tap()
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["profileSaved"].exists)
        app.terminate()
        let reopened = startLocalServer("de", namespace: namespace)
        reopened.buttons["openProfiles"].tap()
        let choose = reopened.buttons["chooseProfile"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        XCTAssertTrue(choose.label.contains("Werkstatt"))
        capture("ProfileList-de")
        choose.tap()
        XCTAssertTrue(reopened.buttons["serverProbe"].waitForExistence(timeout: 5))
        XCTAssertFalse(reopened.buttons["readSaved"].exists)
        XCTAssertFalse(reopened.secureTextFields["serverKey"].exists)
        reopened.buttons["serverProbe"].tap()
        let saved = reopened.buttons["readSaved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertFalse(reopened.secureTextFields["serverKey"].exists)
        capture("ProfileRead-de")
        saved.tap()
        XCTAssertTrue(reopened.staticTexts["serverName"].waitForExistence(timeout: 6))
        reopened.buttons["serverDifferent"].tap()
        XCTAssertFalse(reopened.staticTexts["serverName"].exists)
        enterTarget("lab", in: reopened)
        XCTAssertFalse(reopened.buttons["readSaved"].exists)
        XCTAssertFalse(reopened.buttons["serverRead"].isEnabled)
        tapSetting("serverDifferent", in: reopened)
        reopened.buttons["openProfiles"].tap()
        reopened.buttons["removeProfile"].tap()
        capture("ProfileDelete-de")
        reopened.alerts.buttons["Abbrechen"].tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 4))
        reopened.buttons["removeProfile"].tap()
        reopened.alerts.buttons["Entfernen"].tap()
        XCTAssertTrue(reopened.staticTexts["emptyProfiles"].waitForExistence(timeout: 5))
        XCTAssertFalse(choose.exists)
        reopened.terminate()
        let last = startLocalServer("de", namespace: namespace)
        last.buttons["openProfiles"].tap()
        XCTAssertTrue(last.staticTexts["emptyProfiles"].waitForExistence(timeout: 5))
    }

    func testSavedCertificateChangeRequiresFreshKeyAndSurvivesReopening() {
        let app = startLocalServer()
        enterTarget("rotate", in: app)
        let field = app.secureTextFields["serverKey"]
        field.tap()
        field.typeText("synthetic\n")
        tapSetting("saveServer", in: app)
        app.alerts.textFields.firstMatch.typeText("Office")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        app.terminate()
        app.launchArguments += ["-RBChangedLeaf"]
        func reopen() {
            app.launch()
            app.buttons["openServer"].tap()
            XCTAssertTrue(app.staticTexts["localServerStub"].waitForExistence(timeout: 6))
            app.buttons["openProfiles"].tap()
            app.buttons["chooseProfile"].tap()
            app.buttons["serverProbe"].tap()
        }
        reopen()
        let old = app.staticTexts["previousFingerprint"]
        let new = app.staticTexts["serverFingerprint"]
        let saved = app.buttons["readSaved"]
        guard old.waitForExistence(timeout: 5) else { XCTFail("No comparison for changed leaf"); return }
        XCTAssertFalse(saved.exists)
        XCTAssertFalse(field.exists)
        XCTAssertTrue(app.staticTexts["serverChanged"].exists)
        XCTAssertEqual(old.label, String(repeating: "E9:A5:8B:32:", count: 7) + "AB:B7:67:11")
        capture("CertificateChange-en")
        app.swipeUp()
        XCTAssertTrue(new.waitForExistence(timeout: 4))
        XCTAssertEqual(new.label, Array(repeating: "CD", count: 32).joined(separator: ":"))
        capture("CompareNew-en")
        tapSetting("serverCompared", in: app)
        tapSetting("cancelCertificate", in: app)
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 5))
        app.terminate()
        reopen()
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertTrue(app.buttons["serverTrust"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["serverTrust"].isEnabled)
        tapSetting("serverCompared", in: app)
        tapSetting("serverTrust", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertFalse(saved.exists)
        XCTAssertFalse(app.buttons["replaceKey"].exists)
        XCTAssertFalse(app.buttons["serverRead"].exists)
        let renew = app.buttons["saveCertificate"]
        XCTAssertFalse(renew.isEnabled)
        capture("NewAccess-en")
        field.tap()
        field.typeText("renewed-test\n")
        tapSetting("saveCertificate", in: app)
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["activeProfile"].label, "Office")
        app.terminate()
        reopen()
        XCTAssertTrue(saved.waitForExistence(timeout: 6))
        XCTAssertFalse(old.exists)
        XCTAssertFalse(field.exists)
        saved.tap()
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["serverName"].label, "Test Lab")
        XCTAssertFalse(app.staticTexts["profileSaved"].exists)
        capture("Renewed-en")
    }

    private func startSecondAddress() -> XCUIApplication {
        let app = startLocalServer()
        enterTarget("lab", in: app)
        let field = app.secureTextFields["serverKey"]
        field.tap()
        field.typeText("synthetic\n")
        tapSetting("saveServer", in: app)
        app.alerts.textFields.firstMatch.typeText("Work")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 5))
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        return app
    }

    private func submitSecondAddress(_ host: String, key: String, app: XCUIApplication) {
        app.buttons["addAlternate"].tap()
        enterTarget(host, in: app)
        XCTAssertFalse(app.buttons["readSaved"].exists)
        XCTAssertFalse(app.buttons["serverRead"].exists)
        XCTAssertFalse(app.buttons["saveServer"].exists)
        let field = app.secureTextFields["serverKey"]
        field.tap()
        field.typeText(key + "\n")
        tapSetting("attachAlternate", in: app)
    }

    func testLastReadSurvivesRestartWithoutConnectingAndCanBeRemovedSeparately() {
        let app = startLocalServer()
        enterTarget("dashboard", in: app)
        let field = app.secureTextFields["serverKey"]
        field.tap()
        field.typeText("synthetic\n")
        tapSetting("saveServer", in: app)
        app.alerts.textFields.firstMatch.typeText("Office")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        app.buttons["openServer"].tap()
        XCTAssertTrue(app.staticTexts["localServerStub"].waitForExistence(timeout: 5))
        app.buttons["openProfiles"].tap()
        app.buttons["chooseProfile"].tap()
        let previous = app.buttons["openLastRead"]
        guard previous.waitForExistence(timeout: 5) else { XCTFail("No offline summary"); return }
        XCTAssertFalse(app.buttons["readSaved"].exists)
        capture("LastReadEntry-en")
        previous.tap()
        let warning = app.staticTexts["lastReadUnconfirmed"]
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["lastReadDate"].exists)
        XCTAssertTrue(app.staticTexts["lastReadFree"].label.contains("3 TB"))
        XCTAssertFalse(app.buttons["serverRefresh"].exists)
        XCTAssertFalse(app.buttons["startServerUpdates"].exists)
        XCTAssertFalse(app.staticTexts["Array alert"].exists)
        XCTAssertFalse(app.staticTexts["Lab Guest"].exists)
        XCTAssertFalse(app.buttons["serverAlerts"].exists)
        XCTAssertFalse(app.buttons["readSaved"].exists)
        capture("LastRead-en")
        let remove = app.buttons["removeLastRead"]
        remove.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(warning.exists)
        remove.tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(app.staticTexts["noLastRead"].waitForExistence(timeout: 5))
        capture("LastReadRemoved-en")
        app.buttons["closeLastRead"].tap()
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["readSaved"].exists)
        previous.tap()
        XCTAssertTrue(app.staticTexts["noLastRead"].waitForExistence(timeout: 5))
        app.buttons["closeLastRead"].tap()
        app.buttons["serverProbe"].tap()
        app.buttons["readSaved"].tap()
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["activeProfile"].label, "Office")
        app.buttons["serverDifferent"].tap()
        reviewTarget("dashboard", in: app)
        XCTAssertFalse(previous.exists)
    }

    func testLastReadRemainsAvailableAfterNetworkLossWithoutRestoringLiveDetails() {
        let app = savedRefreshSession("lab")
        app.buttons["simulatePathChange"].tap()
        XCTAssertTrue(app.staticTexts["serverFailure"].waitForExistence(timeout: 4))
        let open = app.buttons["openLastRead"]
        guard open.waitForExistence(timeout: 4) else { XCTFail("No local reading after network loss"); return }
        XCTAssertFalse(app.buttons["readSaved"].exists)
        XCTAssertFalse(app.navigationBars["Lab VM"].exists)
        capture("LastReadLoss-en")
        open.tap()
        XCTAssertTrue(app.staticTexts["lastReadUnconfirmed"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["lastReadFree"].label.contains("2 TB"))
        XCTAssertFalse(app.buttons["serverRefresh"].exists)
        app.buttons["closeLastRead"].tap()
        XCTAssertTrue(app.staticTexts["serverFailure"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["serverProbe"].exists)
        XCTAssertFalse(app.buttons["readSaved"].exists)
    }

    func testLastReadIsBoundToOneAddressAndDisappearsOnBackground() {
        let app = startSecondAddress()
        submitSecondAddress("vpn", key: "remote-test", app: app)
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        app.buttons["chooseProfile"].tap()
        let previous = app.buttons["openLastRead"]
        guard previous.waitForExistence(timeout: 5) else { XCTFail("No summary entry for the selected address"); return }
        previous.tap()
        XCTAssertTrue(app.staticTexts["noLastRead"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["lastReadFree"].exists)
        app.buttons["closeLastRead"].tap()
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        app.buttons["chooseAlternate"].tap()
        previous.tap()
        let free = app.staticTexts["lastReadFree"]
        XCTAssertTrue(free.waitForExistence(timeout: 5))
        XCTAssertTrue(free.label.contains("1 TB"))
        XCTAssertEqual(app.staticTexts["lastReadOrigin"].label, "https://vpn.invalid")
        XCTAssertTrue(app.staticTexts["lastReadUnconfirmed"].exists)
        capture("LastReadVPN-en")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 6))
        XCTAssertFalse(free.exists)
        XCTAssertFalse(previous.exists)
        XCTAssertFalse(app.staticTexts["activeProfile"].exists)
    }

    func testRenameProfileRetainsBothAddressesAndTheirKeysAfterRestart() {
        let app = startSecondAddress()
        submitSecondAddress("vpn", key: "remote-test", app: app)
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        let edit = app.buttons["renameProfile"]
        guard edit.waitForExistence(timeout: 4) else { XCTFail("No rename action for a paired profile"); return }
        edit.tap()
        let input = app.textFields["profileNewName"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "Work")
        XCTAssertTrue(app.staticTexts["https://lab.invalid"].exists)
        XCTAssertTrue(app.staticTexts["https://vpn.invalid"].exists)
        XCTAssertFalse(app.buttons["saveProfileName"].isEnabled)
        capture("RenameSheet-en")
        app.buttons["clearProfileName"].tap()
        XCTAssertFalse(app.buttons["saveProfileName"].isEnabled)
        input.tap()
        input.typeText("Workshop")
        app.buttons["cancelProfileName"].tap()
        let row = app.buttons["chooseProfile"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.label.contains("Workshop"))
        edit.tap()
        XCTAssertEqual(input.value as? String, "Work")
        app.buttons["clearProfileName"].tap()
        input.tap()
        input.typeText("Home lab")
        app.buttons["saveProfileName"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Home lab"))
        XCTAssertTrue(row.label.contains("lab.invalid"))
        XCTAssertTrue(app.buttons["chooseAlternate"].label.contains("vpn.invalid"))
        capture("RenamedList-en")
        app.terminate()
        app.launch()
        app.buttons["openServer"].tap()
        for (button, space) in [("chooseAlternate", "1 TB"), ("chooseProfile", "2 TB")] {
            app.buttons["openProfiles"].tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertTrue(row.label.contains("Home lab"))
            app.buttons[button].tap()
            XCTAssertFalse(app.buttons["readSaved"].exists)
            app.buttons["serverProbe"].tap()
            app.buttons["readSaved"].tap()
            XCTAssertTrue(app.staticTexts["serverSpace"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["activeProfile"].label, "Home lab")
            XCTAssertTrue(app.staticTexts["serverSpace"].label.contains(space))
            if button == "chooseAlternate" { capture("RenamedServer-en") }
            app.buttons["serverDifferent"].tap()
        }
    }

    func testRenameConflictAndBackgroundDiscardDraftWithoutChangingEitherProfile() {
        let app = startSecondAddress()
        app.buttons["closeProfiles"].tap()
        enterTarget("lab", in: app)
        let key = app.secureTextFields["serverKey"]
        key.tap()
        key.typeText("synthetic\n")
        tapSetting("saveServer", in: app)
        app.alerts.textFields.firstMatch.typeText("Office")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        let edit = app.buttons.matching(identifier: "renameProfile").firstMatch
        guard edit.waitForExistence(timeout: 4) else { XCTFail("No rename action for the first profile"); return }
        edit.tap()
        let input = app.textFields["profileNewName"]
        XCTAssertEqual(input.value as? String, "Office")
        app.buttons["clearProfileName"].tap()
        input.tap()
        input.typeText("wOrK")
        app.buttons["saveProfileName"].tap()
        let issue = app.staticTexts["profileRenameIssue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        XCTAssertTrue(issue.label.contains("already in use"))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(app.buttons["saveProfileName"].isEnabled)
        capture("NameConflict-en")
        app.buttons["clearProfileName"].tap()
        input.tap()
        input.typeText("Draft")
        XCTAssertTrue(app.buttons["saveProfileName"].isEnabled)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["openProfiles"].waitForExistence(timeout: 6))
        XCTAssertFalse(input.exists)
        app.buttons["openProfiles"].tap()
        let rows = app.buttons.matching(identifier: "chooseProfile")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Office"))
        XCTAssertTrue(rows.element(boundBy: 1).label.contains("Work"))
    }

    func testPathLossOffersExplicitOtherAddressAndRequiresANewCheck() {
        let app = startSecondAddress()
        submitSecondAddress("vpn", key: "remote-test", app: app)
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        app.tabBars.buttons["VMs"].tap()
        app.buttons["serverVM-vm:test"].tap()
        XCTAssertTrue(app.navigationBars["Lab VM"].waitForExistence(timeout: 4))
        app.buttons["simulatePathChange"].tap()
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Lab VM"].exists)
        XCTAssertFalse(app.buttons["readSaved"].exists)
        let other = app.buttons["reviewOtherAddress"]
        guard other.waitForExistence(timeout: 4) else { XCTFail("No route choice after loss"); return }
        XCTAssertTrue(other.label.contains("https://lab.invalid"))
        XCTAssertEqual(app.staticTexts["serverTarget"].label, "https://vpn.invalid/graphql")
        capture("PathLost-en")
        other.tap()
        let current = app.staticTexts["serverTarget"]
        XCTAssertEqual(current.label, "https://lab.invalid/graphql")
        XCTAssertFalse(app.buttons["readSaved"].exists)
        XCTAssertFalse(app.buttons["simulatePathChange"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(other.exists)
        capture("ReviewRoute-en")
        app.buttons["serverProbe"].tap()
        XCTAssertTrue(app.buttons["readSaved"].waitForExistence(timeout: 6))
        app.buttons["readSaved"].tap()
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["activeAddress"].label, "https://lab.invalid")
        XCTAssertTrue(app.staticTexts["serverSpace"].label.contains("2 TB"))
        capture("PrimaryAgain-en")
        app.buttons["simulatePathChange"].tap()
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        XCTAssertTrue(other.label.contains("https://vpn.invalid"))
        tapSetting("serverDifferent", in: app)
        XCTAssertTrue(app.buttons["openProfiles"].waitForExistence(timeout: 4))
        XCTAssertFalse(other.exists)
        XCTAssertFalse(app.staticTexts["activeProfile"].exists)
    }

    func testCancelBeforeFirstPathEventCannotShowKeyOrTrust() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-RBOfflineServer", "-RBWaitForPath"]
        app.launchEnvironment["RBTestProfiles"] = UUID().uuidString
        app.launch()
        app.buttons["openServer"].tap()
        XCTAssertTrue(app.staticTexts["localServerStub"].waitForExistence(timeout: 5))
        reviewTarget("lab", in: app)
        app.buttons["serverProbe"].tap()
        let cancel = app.buttons["serverCancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        cancel.tap()
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["serverTrusted"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(app.buttons["reviewOtherAddress"].exists)
    }

    func testSecondAddressRequiresOwnKeySurvivesRestartAndDetaches() {
        let app = startSecondAddress()
        guard app.buttons["addAlternate"].waitForExistence(timeout: 4) else { XCTFail("No second address setup"); return }
        submitSecondAddress("vpn", key: "remote-test", app: app)
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["activeProfile"].label, "Work")
        XCTAssertTrue(app.staticTexts["serverSpace"].label.contains("1 TB"))
        XCTAssertEqual(app.staticTexts["activeAddress"].label, "https://vpn.invalid")
        capture("AlternateRead-en")
        app.terminate()
        app.launch()
        app.buttons["openServer"].tap()
        XCTAssertTrue(app.staticTexts["localServerStub"].waitForExistence(timeout: 5))
        app.buttons["openProfiles"].tap()
        let other = app.buttons["chooseAlternate"]
        XCTAssertTrue(other.waitForExistence(timeout: 4))
        XCTAssertTrue(other.label.contains("vpn.invalid"))
        XCTAssertTrue(app.buttons["chooseProfile"].label.contains("lab.invalid"))
        capture("Addresses-en")
        other.tap()
        XCTAssertTrue(app.staticTexts["serverTarget"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["serverTarget"].label, "https://vpn.invalid/graphql")
        XCTAssertFalse(app.buttons["readSaved"].exists)
        app.buttons["serverProbe"].tap()
        app.buttons["readSaved"].tap()
        let space = app.staticTexts["serverSpace"]
        XCTAssertTrue(space.waitForExistence(timeout: 6))
        XCTAssertTrue(space.label.contains("1 TB"))
        XCTAssertEqual(app.staticTexts["activeAddress"].label, "https://vpn.invalid")
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        app.buttons["removeAlternate"].tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(other.waitForExistence(timeout: 4))
        app.buttons["removeAlternate"].tap()
        capture("Detach-en")
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["addAlternate"].waitForExistence(timeout: 5))
        XCTAssertFalse(other.exists)
        app.buttons["chooseProfile"].tap()
        app.buttons["serverProbe"].tap()
        app.buttons["readSaved"].tap()
        XCTAssertTrue(space.waitForExistence(timeout: 6))
        XCTAssertTrue(space.label.contains("2 TB"))
    }

    func testSecondAddressRejectsDifferentServerAndDuplicateWithoutChangingProfile() {
        let app = startSecondAddress()
        guard app.buttons["addAlternate"].waitForExistence(timeout: 4) else { XCTFail("No second address setup"); return }
        app.buttons["addAlternate"].tap()
        let field = app.textFields["serverAddress"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://lab.invalid:443\n")
        app.buttons["serverNext"].tap()
        XCTAssertTrue(app.staticTexts["duplicateAddress"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["serverProbe"].exists)
        capture("Duplicate-en")
        app.buttons["cancelAlternate"].tap()
        app.buttons["openProfiles"].tap()
        submitSecondAddress("dashboard", key: "synthetic", app: app)
        XCTAssertTrue(app.staticTexts["serverFailure"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        XCTAssertFalse(app.buttons["readSaved"].exists)
        capture("WrongServer-en")
        tapSetting("serverDifferent", in: app)
        app.buttons["openProfiles"].tap()
        XCTAssertTrue(app.buttons["addAlternate"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["chooseAlternate"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "chooseProfile").count, 1)
    }

    private func savedRefreshSession(_ host: String) -> XCUIApplication {
        let app = startLocalServer()
        enterTarget(host, in: app)
        let field = app.secureTextFields["serverKey"]
        field.tap()
        field.typeText("synthetic\n")
        tapSetting("saveServer", in: app)
        app.alerts.textFields.firstMatch.typeText("Office")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["serverSpace"].label.contains("2 TB"))
        app.tabBars.buttons["VMs"].tap()
        app.buttons["serverVM-vm:test"].tap()
        XCTAssertTrue(app.navigationBars["Lab VM"].waitForExistence(timeout: 4))
        return app
    }

    private func savedDashboardNetwork(_ host: String = "dashboard") -> XCUIApplication {
        let app = startLocalServer()
        enterTarget(host, in: app)
        let field = app.secureTextFields["serverKey"]
        field.tap()
        field.typeText("synthetic\n")
        tapSetting("saveServer", in: app)
        app.alerts.textFields.firstMatch.typeText("Office")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 6))
        return app
    }

    private func openServerContainer(_ app: XCUIApplication, id: String = "docker:1") {
        let tab = dashboardTab("Containers", in: app)
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        tab.tap()
        let row = app.buttons["serverContainer-" + id]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.navigationBars[id == "docker:1" ? "notes" : "archive"].waitForExistence(timeout: 5))
    }

    /// The connected dashboard has its own floating navigation.
    private func dashboardTab(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    /// Scrolls until the element lies above the floating navigation and the
    /// page rests. Hit testing alone also accepts a covered element.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        let limit = app.buttons["tab-overview"].frame.minY - 12
        for _ in 0..<6 where !element.exists || element.frame.maxY > limit { app.swipeUp() }
        XCTAssertTrue(element.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func flipViewOnly(_ app: XCUIApplication) {
        let toggle = app.switches["viewOnly"].firstMatch
        reveal(toggle, in: app)
        let before = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        XCTAssertNotEqual(toggle.value as? String, before)
    }

    private func chooseArrayAction(_ name: String, in app: XCUIApplication) {
        let menu = app.buttons["arrayOptions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        for _ in 0..<4 where !menu.isHittable { app.swipeDown() }
        let item = app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
        menu.tap()
        XCTAssertTrue(item.waitForExistence(timeout: 4))
        XCTAssertTrue(item.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        item.tap()
    }

    func testReturnFromBackgroundKeepsPageAndValuesWithoutAWarning() {
        let app = liveControls()
        dashboardTab("Storage", in: app).tap()
        let pools = app.buttons["storagePools"]
        XCTAssertTrue(pools.waitForExistence(timeout: 5))
        pools.tap()
        XCTAssertTrue(app.buttons["drive-lab-cache"].waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        XCTAssertTrue(pools.waitForExistence(timeout: 2))
        XCTAssertTrue(pools.isSelected)
        XCTAssertTrue(app.buttons["drive-lab-cache"].exists)
        XCTAssertFalse(app.staticTexts["serverStale"].exists)
    }

    private func liveControls() -> XCUIApplication {
        let app = startLocalServer(live: true)
        enterTarget("dashboard", in: app)
        app.buttons["serverLogin"].tap()
        XCTAssertTrue(app.buttons["offlineGrant"].waitForExistence(timeout: 5))
        app.buttons["offlineGrant"].tap()
        XCTAssertTrue(app.buttons["serverSwitcher"].waitForExistence(timeout: 8))
        return app
    }

    func testServerPinPersistsAndSelectionOnlyAffectsEligibleContainers() {
        let app = liveControls()
        openServerContainer(app)
        let pin = app.buttons["serverPin"]
        for _ in 0..<4 where !pin.isHittable { app.swipeUp() }
        XCTAssertEqual(pin.label, "Pin")
        pin.tap()
        XCTAssertTrue(pin.wait(for: \.label, toEqual: "Unpin", timeout: 4))
        app.terminate()
        app.launch()
        let tab = dashboardTab("Containers", in: app)
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        XCTAssertTrue(app.staticTexts["Pinned"].waitForExistence(timeout: 6))
        app.buttons["serverSelect"].tap()
        let row = app.buttons["choose-docker:1"]
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        row.tap()
        XCTAssertTrue(app.buttons["action-ContainerStop"].exists)
        XCTAssertFalse(app.buttons["action-ContainerStart"].exists)
        let second = app.buttons["choose-docker:2"]
        if !second.isHittable { app.swipeUp() }
        second.tap()
        XCTAssertTrue(app.buttons["action-ContainerStart"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["action-ContainerStart"].isEnabled)
        app.buttons["action-ContainerStop"].tap()
        let dialog = app.otherElements["confirmation"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 3))
        let text = dialog.staticTexts.allElementsBoundByIndex.map(\.label).joined()
        XCTAssertTrue(text.contains("notes"))
        XCTAssertFalse(text.contains("archive"))
        app.buttons["cancelAction"].tap()
        app.buttons["serverSelect"].tap()
        if !app.buttons["action-CheckForUpdates"].isHittable { app.swipeDown() }
        app.buttons["action-CheckForUpdates"].tap()
        let result = app.staticTexts["actionResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        XCTAssertEqual(result.label, "Action completed")
    }

    func testViewOnlyHidesDockerActionsAndSelectionButKeepsDetails() {
        let app = liveControls()
        dashboardTab("Manage", in: app).tap()
        let toggle = app.switches["viewOnly"].firstMatch
        flipViewOnly(app)
        XCTAssertEqual(toggle.value as? String, "1")
        defer {
            dashboardTab("Manage", in: app).tap()
            flipViewOnly(app)
        }
        openServerContainer(app)
        XCTAssertFalse(app.buttons["action-ContainerRestart"].exists)
        XCTAssertFalse(app.buttons["action-ContainerStop"].exists)
        XCTAssertTrue(app.buttons["serverPin"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["serverContainer-docker:1"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["serverSelect"].exists)
        XCTAssertFalse(app.buttons["action-CheckForUpdates"].exists)
        XCTAssertFalse(app.buttons["action-ContainerUpdate"].exists)
    }

    func testLiveParityStartPauseResumeAndCancelUseCurrentRun() {
        let app = liveControls()
        dashboardTab("Storage", in: app).tap()
        let dialog = app.otherElements["confirmation"]
        for (command, confirm) in [("Start", true), ("Pause", false), ("Resume", false), ("Cancel", true)] {
            if command == "Start" {
                chooseArrayAction("Check without corrections", in: app)
                guard dialog.waitForExistence(timeout: 4) else { XCTFail("No confirmation"); return }
                XCTAssertTrue(dialog.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("Lab North") })
                app.buttons["confirmAction"].tap()
                continue
            }
            let button = app.buttons["action-Parity" + command]
            guard button.waitForExistence(timeout: 8) else { XCTFail("Missing parity " + command); return }
            reveal(button, in: app)
            XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 8))
            button.tap()
            if confirm {
                guard dialog.waitForExistence(timeout: 4) else { XCTFail("No confirmation"); return }
                XCTAssertTrue(dialog.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("Lab North") })
                app.buttons["confirmAction"].tap()
            }
            guard button.waitForNonExistence(timeout: 8) else { XCTFail("Stale command " + command); return }
            XCTAssertFalse(dialog.exists)
        }
        chooseArrayAction("Check without corrections", in: app)
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        app.buttons["cancelAction"].tap()
    }

    func testStorageChecksCorrectingWarningAndRequiresSlideToStop() {
        let app = liveControls()
        dashboardTab("Storage", in: app).tap()
        let restart = app.buttons["action-SetArrayState"]
        chooseArrayAction("Check and correct parity", in: app)
        let dialog = app.otherElements["confirmation"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 4))
        let warning = dialog.staticTexts.allElementsBoundByIndex.map(\.label).joined()
        XCTAssertTrue(warning.contains("Lab North"))
        XCTAssertTrue(warning.contains("write"))
        app.buttons["cancelAction"].tap()
        chooseArrayAction("Stop array", in: app)
        let slider = app.descendants(matching: .any)["arraySlide"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Lab North"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["arrayEffects"].firstMatch.label.contains("1"))
        slider.tap()
        XCTAssertTrue(slider.exists)
        let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        start.press(forDuration: 0.15, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)))
        let result = app.staticTexts["actionResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertEqual(result.label, "Action completed")
        XCTAssertTrue(restart.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        restart.tap()
        let pass = app.secureTextFields["arrayPassword"]
        XCTAssertTrue(pass.waitForExistence(timeout: 6))
        pass.tap()
        pass.typeText("fixture-pass")
        app.buttons["confirmArrayStart"].tap()
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertEqual(result.label, "Action completed")
    }

    func testAdminEditorsRequireNewDeviceApprovalFromShareAndContainerDetails() {
        let app = liveControls()
        dashboardTab("Manage", in: app).tap()
        guard app.buttons["serverShares"].waitForExistence(timeout: 5) else { XCTFail(); return }
        app.buttons["serverShares"].tap()
        guard app.buttons["share-s3"].waitForExistence(timeout: 5) else { XCTFail(); return }
        app.buttons["share-s3"].tap()
        for id in ["adminShare", "adminTemplate"] {
            if id == "adminTemplate" { openServerContainer(app) }
            tapSetting(id, in: app)
            XCTAssertTrue(app.staticTexts["adminDenied"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.webViews.firstMatch.exists)
            app.buttons["closeAdmin"].tap()
            XCTAssertTrue(app.staticTexts["adminDenied"].waitForNonExistence(timeout: 5))
        }
    }

    func testManagementRequiresAuthenticationAndHidesWebAccessInViewOnlyMode() {
        let app = liveControls()
        dashboardTab("Manage", in: app).tap()
        let web = app.buttons["serverWebPages"]
        guard web.waitForExistence(timeout: 6) else { XCTFail("No protected administration entry"); return }
        if !web.isHittable { app.swipeUp() }
        web.tap()
        XCTAssertTrue(app.buttons["closeAdminPages"].waitForExistence(timeout: 5))
        app.buttons["closeAdminPages"].tap()
        let dashboard = app.buttons["admin-Dashboard"]
        XCTAssertTrue(dashboard.waitForExistence(timeout: 5))
        dashboard.tap()
        let denied = app.staticTexts["adminDenied"]
        XCTAssertTrue(denied.waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        app.buttons["closeAdmin"].tap()
        flipViewOnly(app)
        for _ in 0..<4 { app.swipeDown() }
        XCTAssertFalse(web.exists)
        XCTAssertFalse(dashboard.exists)
        flipViewOnly(app)
        for _ in 0..<4 where !web.isHittable { app.swipeDown() }
        XCTAssertTrue(web.waitForExistence(timeout: 4))
    }

    func testReadOnlyGrantRedirectsToSignInWithoutExposingActions() {
        let app = startLocalServer(live: true)
        enterTarget("nologs", in: app)
        app.buttons["serverLogin"].tap()
        guard app.buttons["offlineGrant"].waitForExistence(timeout: 5) else { XCTFail(); return }
        app.buttons["offlineGrant"].tap()
        guard app.buttons["serverSwitcher"].waitForExistence(timeout: 8) else { XCTFail(); return }
        dashboardTab("Containers", in: app).tap()
        XCTAssertTrue(app.buttons["serverContainer-docker:1"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["serverSelect"].exists)
        XCTAssertFalse(app.buttons["action-CheckForUpdates"].exists)
        dashboardTab("Overview", in: app).tap()
        let settings = app.buttons["overviewSettings"]
        guard settings.waitForExistence(timeout: 5) else { XCTFail(); return }
        settings.tap()
        let login = app.buttons["requestControl"]
        for _ in 0..<3 where !login.isHittable { app.swipeUp() }
        login.tap()
        XCTAssertTrue(app.buttons["serverLogin"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["serverSwitcher"].exists)
        XCTAssertFalse(app.buttons["offlineGrant"].exists)
    }

    func testLiveOverviewRoutesAndHiddenUsagePersistWithoutHidingProblems() {
        let app = liveControls()
        let settings = app.buttons["overviewSettings"]
        guard settings.waitForExistence(timeout: 5) else { XCTFail("Missing overview settings"); return }
        XCTAssertTrue(app.staticTexts["serverUptime"].exists)
        let chart = app.descendants(matching: .any)["serverCPUHistory"].firstMatch
        for _ in 0..<4 where !chart.isHittable { app.swipeUp() }
        XCTAssertTrue(chart.exists)
        let jump = app.buttons["liveContainersCount"]
        if !jump.isHittable { app.swipeUp() }
        jump.tap()
        XCTAssertTrue(app.buttons["serverContainer-docker:1"].waitForExistence(timeout: 5))
        dashboardTab("Overview", in: app).tap()
        for _ in 0..<4 where !settings.isHittable { app.swipeDown() }
        settings.tap()
        app.buttons["overviewLayout"].tap()
        let toggle = app.switches["liveLayout-usage"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        app.swipeUp()
        XCTAssertFalse(chart.exists)
        XCTAssertTrue(app.buttons["warning-disk3"].exists)
        for _ in 0..<4 where !settings.isHittable { app.swipeDown() }
        settings.tap()
        app.buttons["overviewLayout"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
    }

    func testLiveAlertsArchiveOneCancelAllThenArchiveTheRemainder() {
        let app = liveControls()
        app.buttons["serverAlerts"].tap()
        let single = app.buttons["archive-n1"]
        guard single.waitForExistence(timeout: 5) else { XCTFail("No archive action"); return }
        single.tap()
        XCTAssertTrue(single.waitForNonExistence(timeout: 5))
        let all = app.buttons["action-NotificationArchiveAll"]
        XCTAssertTrue(all.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        if !all.isHittable { app.swipeUp() }
        all.tap()
        let dialog = app.otherElements["confirmation"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 4))
        XCTAssertTrue(dialog.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("Lab North") })
        app.buttons["cancelAction"].tap()
        XCTAssertTrue(all.exists)
        all.tap()
        app.buttons["confirmAction"].tap()
        XCTAssertTrue(all.waitForNonExistence(timeout: 6))
        app.buttons["alertsArchive"].tap()
        XCTAssertTrue(app.buttons["notice-n1"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["notice-n2"].exists)
        XCTAssertTrue(app.buttons["notice-n3"].exists)
        XCTAssertFalse(all.exists)
        XCTAssertFalse(single.exists)
    }

    func testVMCardStartsThenRequiresConfirmationForForcedStop() {
        let app = liveControls()
        dashboardTab("VMs", in: app).tap()
        let start = app.buttons["action-VmStart"]
        guard start.waitForExistence(timeout: 5) else { XCTFail("No VM start control"); return }
        start.tap()
        let result = app.staticTexts["actionResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertEqual(result.label, "Action completed")
        let power = app.buttons["action-VmStop"]
        XCTAssertTrue(power.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        app.buttons["vmOptions-vm:1"].tap()
        app.buttons["Force stop"].firstMatch.tap()
        let dialog = app.otherElements["confirmation"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 4))
        let text = dialog.staticTexts.allElementsBoundByIndex.map(\.label).joined()
        XCTAssertTrue(text.contains("Lab Guest"))
        XCTAssertTrue(text.contains("Lab North"))
        XCTAssertTrue(text.contains("data"))
        app.buttons["cancelAction"].tap()
        XCTAssertTrue(power.isEnabled)
        power.tap()
        app.buttons["confirmAction"].tap()
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 8))
    }

    func testLiveContainerConfirmsAgainstServerAndCanCancelOrRestart() {
        let app = liveControls()
        openServerContainer(app)
        let restart = app.buttons["action-ContainerRestart"]
        guard restart.waitForExistence(timeout: 4) else { XCTFail("Missing restart control"); return }
        restart.tap()
        let dialog = app.otherElements["confirmation"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 3))
        XCTAssertTrue(dialog.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("Lab North") })
        XCTAssertTrue(dialog.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("notes") })
        app.buttons["cancelAction"].tap()
        XCTAssertFalse(app.staticTexts["actionResult"].exists)
        restart.tap()
        app.buttons["confirmAction"].tap()
        XCTAssertTrue(app.staticTexts["actionResult"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["actionResult"].label, "Action completed")
    }

    func testServerLogsReadOnlyWhileVisibleAndSearchNewestFirst() {
        let app = savedDashboardNetwork()
        openServerContainer(app)
        let logs = app.buttons["serverLogs"]
        guard logs.waitForExistence(timeout: 4) else { XCTFail("No server log option"); return }
        XCTAssertFalse(app.staticTexts["Worker online"].exists)
        tapSetting("serverLogs", in: app)
        let latest = app.staticTexts["serverLogLine-0"]
        XCTAssertTrue(latest.waitForExistence(timeout: 5))
        XCTAssertEqual(latest.label, "Worker online")
        XCTAssertEqual(app.staticTexts["serverLogLine-1"].label, "Sync completed")
        XCTAssertFalse(app.buttons["serverMeasure"].exists && app.buttons["serverMeasure"].isHittable)
        capture("ServerLogs-en")
        XCTAssertTrue(latest.wait(for: \.label, toEqual: "Queue cleared", timeout: 10))
        XCTAssertFalse(app.staticTexts["Worker online"].exists)
        let search = app.textFields["serverLogSearch"]
        search.tap()
        search.typeText("sYnC\n")
        XCTAssertTrue(latest.wait(for: \.label, toEqual: "Sync completed", timeout: 4))
        XCTAssertFalse(app.staticTexts["serverLogLine-1"].exists)
        capture("ServerLogSearch-en")
        search.tap()
        search.typeText("nothing\n")
        XCTAssertTrue(app.staticTexts["No matching entries"].waitForExistence(timeout: 4))
        XCTAssertFalse(latest.exists)
        app.buttons["Clear search"].tap()
        XCTAssertTrue(latest.waitForExistence(timeout: 4))
        XCTAssertEqual(latest.label, "Queue cleared")
        app.buttons["closeServerLogs"].tap()
        XCTAssertTrue(logs.waitForExistence(timeout: 5))
        XCTAssertFalse(search.exists)
        XCTAssertFalse(latest.exists)
        app.buttons["serverDifferent"].tap()
        enterTarget("dashboard", in: app)
        loadLocalServer(app)
        openServerContainer(app)
        XCTAssertFalse(logs.exists)
        XCTAssertFalse(latest.exists)
    }

    func testDockerGrantAloneDoesNotExposeServerLogs() {
        let app = savedDashboardNetwork("nologs")
        openServerContainer(app)
        XCTAssertTrue(app.buttons["serverMeasure"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["serverLogs"].exists)
        XCTAssertFalse(app.textFields["serverLogSearch"].exists)
        XCTAssertFalse(app.staticTexts["serverLogLine-0"].exists)
        capture("ServerLogDenied-en")
    }

    func testServerLogErrorDropsPartialMessagesAndCanRetry() {
        let app = savedDashboardNetwork("badlogs")
        openServerContainer(app)
        tapSetting("serverLogs", in: app)
        let retry = app.buttons["retryServerLogs"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["PRIVATE"].exists)
        XCTAssertFalse(app.staticTexts["serverLogLine-0"].exists)
        capture("ServerLogError-en")
        retry.tap()
        XCTAssertTrue(app.staticTexts["serverLogLine-0"].waitForExistence(timeout: 5))
        XCTAssertFalse(retry.exists)
        app.buttons["closeServerLogs"].tap()
    }

    func testEmptyServerLogsAndDelayedBackgroundAreIsolated() {
        let app = savedDashboardNetwork("slowlogs")
        openServerContainer(app, id: "docker:2")
        tapSetting("serverLogs", in: app)
        XCTAssertTrue(app.staticTexts["No entries"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["retryServerLogs"].exists)
        capture("ServerLogEmpty-en")
        app.buttons["closeServerLogs"].tap()
        app.navigationBars["archive"].buttons.firstMatch.tap()
        app.buttons["serverContainer-docker:1"].tap()
        tapSetting("serverLogs", in: app)
        let progress = app.activityIndicators["serverLogLoading"]
        XCTAssertTrue(progress.waitForExistence(timeout: 4))
        app.buttons["closeServerLogs"].tap()
        tapSetting("serverLogs", in: app)
        XCTAssertTrue(progress.waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["serverDetailHeading"].exists)
        XCTAssertFalse(app.staticTexts["serverLogLine-0"].exists)
        XCTAssertFalse(progress.exists)
    }

    func testServerContainerSizesRequireSavedAccessAndAnExplicitRequest() {
        let app = savedDashboardNetwork()
        openServerContainer(app)
        let measure = app.buttons["serverMeasure"]
        guard measure.waitForExistence(timeout: 4) else { XCTFail("Missing on-demand size check"); return }
        XCTAssertFalse(app.staticTexts["serverRootSize"].exists)
        XCTAssertFalse(app.buttons["logs"].exists)
        capture("MeasureEntry-en")
        measure.tap()
        let root = app.staticTexts["serverRootSize"]
        XCTAssertTrue(root.waitForExistence(timeout: 5))
        XCTAssertEqual(root.label, "1.5 GB")
        XCTAssertEqual(app.staticTexts["serverWritableSize"].label, "24 MB")
        XCTAssertEqual(app.staticTexts["serverLogSize"].label, "0 B")
        capture("Measured-en")
        app.buttons["closeServerSizes"].tap()
        XCTAssertTrue(measure.waitForExistence(timeout: 5))
        XCTAssertFalse(root.exists)
        app.navigationBars["notes"].buttons.firstMatch.tap()
        app.buttons["serverContainer-docker:2"].tap()
        measure.tap()
        XCTAssertTrue(root.waitForExistence(timeout: 5))
        XCTAssertEqual(root.label, "Unavailable")
        XCTAssertEqual(app.staticTexts["serverLogSize"].label, "2 MB")
        capture("MeasuredUnknown-en")
        app.buttons["closeServerSizes"].tap()
        app.buttons["serverDifferent"].tap()
        enterTarget("dashboard", in: app)
        loadLocalServer(app)
        openServerContainer(app)
        XCTAssertFalse(measure.exists)
        XCTAssertFalse(root.exists)
    }

    func testIncompleteServerMeasurementLeavesDetailAndOffersNoPartialValues() {
        let app = savedDashboardNetwork("badsizes")
        openServerContainer(app)
        app.buttons["serverMeasure"].tap()
        XCTAssertTrue(app.staticTexts["This section could not be loaded."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["serverRootSize"].exists)
        XCTAssertFalse(app.staticTexts["PRIVATE"].exists)
        capture("MeasureError-en")
        app.buttons["closeServerSizes"].tap()
        XCTAssertTrue(app.buttons["serverMeasure"].waitForExistence(timeout: 5))
    }

    func testPendingServerMeasurementClearsOnCloseAndBackground() {
        let app = savedDashboardNetwork("slowsizes")
        openServerContainer(app)
        let measure = app.buttons["serverMeasure"]
        measure.tap()
        let progress = app.activityIndicators["serverMeasuring"]
        XCTAssertTrue(progress.waitForExistence(timeout: 4))
        app.buttons["closeServerSizes"].tap()
        XCTAssertTrue(measure.waitForExistence(timeout: 4))
        measure.tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["serverRootSize"].exists)
        XCTAssertFalse(progress.exists)
        XCTAssertFalse(measure.exists)
    }

    private func openServerHistory(_ app: XCUIApplication) {
        app.buttons["viewStorage"].tap()
        let button = app.buttons["serverParityHistory"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        if !button.isHittable { app.swipeUp() }
        button.tap()
        let heading = app.staticTexts["serverDetailHeading"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertEqual(heading.label, "Parity history")
        let underlying = app.staticTexts["parityPhase"]
        XCTAssertFalse(underlying.exists && underlying.isHittable)
    }

    func testParityHistoryLoadsOnlyForTheSavedServerAndClosesOnSwitch() {
        let app = savedDashboardNetwork()
        openServerHistory(app)
        let latest = app.staticTexts["serverHistoryPhase-0"]
        XCTAssertTrue(latest.waitForExistence(timeout: 4))
        XCTAssertEqual(latest.label, "Failed")
        XCTAssertTrue(latest.isHittable)
        XCTAssertEqual(app.staticTexts["serverHistoryPhase-1"].label, "Completed")
        let speed = app.descendants(matching: .any)["serverHistorySpeed-0"]
        XCTAssertEqual(speed.value as? String, "128.5 MB/s")
        XCTAssertFalse(app.staticTexts["Canceled"].exists)
        capture("ServerRuns-en")
        app.buttons["closeServerHistory"].tap()
        XCTAssertTrue(app.buttons["serverParityHistory"].waitForExistence(timeout: 4))
        app.buttons["serverDifferent"].tap()
        enterTarget("dashboard", in: app)
        loadLocalServer(app)
        XCTAssertTrue(app.buttons["viewStorage"].waitForExistence(timeout: 5))
        app.buttons["viewStorage"].tap()
        XCTAssertTrue(app.buttons["drive-disk3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["serverParityHistory"].exists)
        XCTAssertFalse(speed.exists)
    }

    func testClosingPendingHistoryAndBackgroundDropEveryResult() {
        let app = savedDashboardNetwork("longruns")
        openServerHistory(app)
        XCTAssertTrue(app.activityIndicators["historyLoading"].waitForExistence(timeout: 4))
        app.buttons["closeServerHistory"].tap()
        XCTAssertTrue(app.buttons["serverParityHistory"].waitForExistence(timeout: 4))
        tapSetting("serverParityHistory", in: app)
        XCTAssertTrue(app.activityIndicators["historyLoading"].waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["serverDetailHeading"].exists)
        XCTAssertFalse(app.buttons["serverParityHistory"].exists)
        XCTAssertFalse(app.staticTexts["Failed"].exists)
    }

    func testMissingHistoryFileAndPartialHistoryHaveDistinctScreens() {
        for (host, expected, shot) in [
            ("noruns", "No recorded parity checks.", "NoRuns-en"),
            ("badruns", "This section could not be loaded.", "BadRuns-en")
        ] {
            let app = savedDashboardNetwork(host)
            openServerHistory(app)
            XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts[expected].isHittable)
            XCTAssertFalse(app.staticTexts["serverHistoryPhase-0"].exists)
            XCTAssertFalse(app.staticTexts["PRIVATE"].exists)
            capture(shot)
            app.buttons["closeServerHistory"].tap()
            XCTAssertTrue(app.buttons["drive-disk3"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    private func startDetailUpdates(_ app: XCUIApplication) {
        app.buttons["startServerUpdates"].tap()
        app.alerts.buttons["Start automatic refresh"].tap()
        XCTAssertTrue(app.buttons["stopServerUpdates"].waitForExistence(timeout: 4))
    }

    func testRecheckedTabsReturnFromNoticeAndShareToTheirOwnLists() {
        let app = savedDashboardNetwork("lists")
        let tabs = app.tabBars.buttons
        app.buttons["serverAlerts"].tap()
        app.buttons["Archive"].tap()
        app.buttons["notice-a2"].tap()
        XCTAssertTrue(app.staticTexts["noticeBody"].waitForExistence(timeout: 4))
        startDetailUpdates(app)
        tabs["Storage"].tap()
        XCTAssertTrue(app.buttons["storageShares"].waitForExistence(timeout: 6))
        app.buttons["storageShares"].tap()
        app.buttons["share-s3"].tap()
        XCTAssertTrue(app.navigationBars["media"].waitForExistence(timeout: 4))
        tabs["Overview"].tap()
        XCTAssertTrue(app.staticTexts["checkingTab"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["noticeBody"].exists)
        guard app.staticTexts["noticeBody"].waitForExistence(timeout: 6) else { XCTFail("Lost archived notice"); return }
        XCTAssertEqual(app.staticTexts["noticeBody"].label, "Archived event")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["notice-a2"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["notice-n1"].exists)
        capture("ArchiveBack-en")
        tabs["Storage"].tap()
        XCTAssertTrue(app.staticTexts["checkingTab"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["usedShare"].exists)
        guard app.navigationBars["media"].waitForExistence(timeout: 6) else { XCTFail("Lost share"); return }
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["share-s3"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["storageShares"].isSelected)
        XCTAssertFalse(app.buttons["drive-disk3"].exists)
        capture("SharesBack-en")
        tabs["Overview"].tap()
        XCTAssertTrue(app.buttons["notice-a2"].waitForExistence(timeout: 6))
        app.buttons["stopServerUpdates"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["viewStorage"].tap()
        XCTAssertTrue(app.buttons["drive-disk3"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["storageArray"].isSelected)
    }

    func testNetworkSurvivesUnrelatedChangesUntilItsOwnPermissionIsLost() {
        let app = savedDashboardNetwork("pages")
        app.tabBars.buttons["Manage"].tap()
        app.buttons["serverInterfaces"].tap()
        XCTAssertTrue(app.staticTexts["192.0.2.10"].waitForExistence(timeout: 4))
        startDetailUpdates(app)
        let updated = app.staticTexts["192.0.2.11"]
        guard updated.waitForExistence(timeout: 5) else { XCTFail("Unrelated change closed Network"); return }
        XCTAssertFalse(app.staticTexts["192.0.2.10"].exists)
        capture("NetworkKept-en")
        app.buttons["serverRefresh"].tap()
        XCTAssertTrue(app.buttons["serverPower"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["serverInterfaces"].exists)
        XCTAssertFalse(app.navigationBars["Network"].exists)
        XCTAssertFalse(updated.exists)
        capture("NetworkRevoked-en")
    }

    func testPowerRefreshesInPlaceButCannotFollowAnotherUPS() {
        let app = savedDashboardNetwork("pages")
        app.tabBars.buttons["Manage"].tap()
        app.buttons["serverPower"].tap()
        XCTAssertTrue(app.staticTexts["90 W"].waitForExistence(timeout: 4))
        startDetailUpdates(app)
        guard app.staticTexts["103 W"].waitForExistence(timeout: 5) else { XCTFail("Lost UPS detail"); return }
        XCTAssertTrue(app.staticTexts["Lab UPS"].exists)
        XCTAssertFalse(app.staticTexts["90 W"].exists)
        capture("PowerKept-en")
        app.buttons["serverRefresh"].tap()
        XCTAssertTrue(app.buttons["serverPower"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Lab UPS"].exists)
        XCTAssertFalse(app.staticTexts["Spare UPS"].exists)
        app.buttons["serverPower"].tap()
        XCTAssertTrue(app.staticTexts["Spare UPS"].waitForExistence(timeout: 4))
        capture("PowerReopened-en")
    }

    func testAlertBodyTracksCurrentIDAndReturnsToListOnRemoval() {
        let app = savedDashboardNetwork("pages")
        app.buttons["serverAlerts"].tap()
        app.buttons["notice-n1"].tap()
        let body = app.staticTexts["noticeBody"]
        XCTAssertEqual(body.label, "Laboratory event")
        startDetailUpdates(app)
        let current = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Check array cables'"), object: body)
        guard XCTWaiter.wait(for: [current], timeout: 5) == .completed else {
            XCTFail("Notice lost or stale")
            return
        }
        capture("AlertKept-en")
        app.buttons["serverRefresh"].tap()
        XCTAssertTrue(app.buttons["notice-n9"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["notice-n1"].exists)
        XCTAssertFalse(body.exists)
        capture("AlertRemoved-en")
    }

    func testDriveDetailTracksIDAndRejectsSameNameReplacement() {
        let app = savedDashboardNetwork("pages")
        app.buttons["viewStorage"].tap()
        app.buttons["drive-disk3"].tap()
        let errors = app.descendants(matching: .any)["readErrors"]
        XCTAssertEqual(errors.value as? String, "4")
        startDetailUpdates(app)
        let current = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '7'"), object: errors)
        guard XCTWaiter.wait(for: [current], timeout: 5) == .completed else {
            XCTFail("Drive lost or stale")
            return
        }
        capture("DriveKept-en")
        app.buttons["serverRefresh"].tap()
        XCTAssertTrue(app.buttons["drive-disk3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["disk3"].exists)
        XCTAssertFalse(errors.exists)
        app.buttons["drive-disk3"].tap()
        XCTAssertEqual(errors.value as? String, "7")
        app.buttons["simulatePathChange"].tap()
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 5))
        XCTAssertFalse(errors.exists)
    }

    func testSwitchTabsChecksOnlyNewDataAndDoesNotShowOldVMWhileWaiting() {
        let app = savedDashboardNetwork("focus")
        let tabs = app.tabBars.buttons
        tabs["Containers"].tap()
        app.buttons["startServerUpdates"].tap()
        app.alerts.buttons["Start automatic refresh"].tap()
        let current = app.buttons["serverContainer-docker:3"]
        XCTAssertTrue(current.waitForExistence(timeout: 5))
        current.tap()
        XCTAssertTrue(app.staticTexts["lab/image:v4"].waitForExistence(timeout: 4))
        capture("ContainersActive-en")
        tabs["VMs"].tap()
        let checking = app.staticTexts["checkingTab"]
        guard checking.waitForExistence(timeout: 3) else { XCTFail("No pending tab check"); return }
        capture("CheckingTab-en")
        XCTAssertFalse(app.buttons["serverVM-vm:1"].exists)
        let fresh = app.buttons["serverVM-vm:2"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 7))
        XCTAssertFalse(checking.exists)
        fresh.tap()
        XCTAssertTrue(app.navigationBars["Current Guest"].waitForExistence(timeout: 4))
        capture("CurrentVM-en")
        tabs["Containers"].tap()
        XCTAssertTrue(app.staticTexts["lab/image:v4"].waitForExistence(timeout: 5))
        app.buttons["stopServerUpdates"].tap()
        XCTAssertFalse(checking.exists)
    }

    func testLeavingSlowTabCannotPublishItsReplyOrRestartAfterStopping() {
        let app = savedDashboardNetwork("focus")
        app.buttons["startServerUpdates"].tap()
        app.alerts.buttons["Start automatic refresh"].tap()
        XCTAssertTrue(app.staticTexts["serverUpdating"].waitForExistence(timeout: 5))
        app.buttons["viewStorage"].tap()
        XCTAssertTrue(app.buttons["storageArray"].waitForExistence(timeout: 5))
        app.tabBars.buttons["VMs"].tap()
        let checking = app.staticTexts["checkingTab"]
        guard checking.waitForExistence(timeout: 3) else { XCTFail("Missing recheck"); return }
        app.tabBars.buttons["Manage"].tap()
        XCTAssertTrue(app.buttons["serverShares"].waitForExistence(timeout: 5))
        XCTAssertFalse(checking.exists)
        app.buttons["stopServerUpdates"].tap()
        app.tabBars.buttons["VMs"].tap()
        XCTAssertTrue(app.buttons["serverVM-vm:1"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["serverVM-vm:2"].exists)
        XCTAssertFalse(app.staticTexts["serverUpdating"].exists)
        XCTAssertTrue(app.staticTexts["serverStale"].exists)
        capture("AfterStop-en")
    }

    func testManagedNetworkUpdatesInPlaceAndStopsWithSession() {
        let app = savedDashboardNetwork()
        app.tabBars.buttons["Manage"].tap()
        app.buttons["serverInterfaces"].tap()
        let address = app.staticTexts["192.0.2.10"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["2 MB/s"].exists)
        let hint = app.staticTexts["rateHint"]
        XCTAssertTrue(hint.waitForExistence(timeout: 3))
        XCTAssertTrue(hint.label.contains("Start automatic refresh"))
        app.buttons["startServerUpdates"].tap()
        app.alerts.buttons["Start automatic refresh"].tap()
        XCTAssertTrue(app.staticTexts["serverUpdating"].waitForExistence(timeout: 4))
        XCTAssertTrue(hint.label.contains("two valid"))
        capture("TrafficWaiting-en")
        guard app.staticTexts["2 MB/s"].waitForExistence(timeout: 16) else {
            XCTFail("No receiving rate in the open network detail")
            return
        }
        XCTAssertTrue(app.staticTexts["500 KB/s"].exists)
        XCTAssertTrue(address.exists)
        XCTAssertFalse(hint.exists)
        capture("Traffic-en")
        app.buttons["stopServerUpdates"].tap()
        XCTAssertTrue(app.buttons["startServerUpdates"].waitForExistence(timeout: 4))
        XCTAssertTrue(address.exists)
        XCTAssertFalse(app.staticTexts["2 MB/s"].exists)
        XCTAssertFalse(app.staticTexts["500 KB/s"].exists)
        XCTAssertTrue(hint.label.contains("Start automatic refresh"))
        capture("TrafficStopped-en")
        app.buttons["serverDifferent"].tap()
        XCTAssertTrue(app.buttons["openProfiles"].waitForExistence(timeout: 4))
        XCTAssertFalse(address.exists)
    }

    func testOverviewNetworkLosesRatesAndDetailOnDenial() {
        let app = savedDashboardNetwork()
        tapSetting("metric-network", in: app)
        let address = app.staticTexts["192.0.2.10"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        app.buttons["startServerUpdates"].tap()
        app.alerts.buttons["Start automatic refresh"].tap()
        guard app.staticTexts["2 MB/s"].waitForExistence(timeout: 16) else {
            XCTFail("No second sample in the overview route")
            return
        }
        app.buttons["serverRefresh"].tap()
        XCTAssertTrue(app.staticTexts["3 MB/s"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1 MB/s"].exists)
        capture("TrafficForced-en")
        app.buttons["serverRefresh"].tap()
        XCTAssertTrue(app.navigationBars["Network"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(address.exists)
        XCTAssertFalse(app.staticTexts["3 MB/s"].exists)
        XCTAssertTrue(app.buttons["stopServerUpdates"].exists)
        app.tabBars.buttons["Manage"].tap()
        XCTAssertTrue(app.buttons["serverShares"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["serverInterfaces"].exists)
        capture("TrafficDenied-en")
    }

    func testAutomaticRefreshRevokesOpenDetailAndStopsOnProfileExit() {
        let app = savedRefreshSession("refresh")
        let start = app.buttons["startServerUpdates"]
        guard start.waitForExistence(timeout: 4) else { XCTFail("No opt-in refresh from detail"); return }
        start.tap()
        let confirm = app.alerts.buttons["Start automatic refresh"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Lab VM"].exists)
        XCTAssertFalse(app.buttons["stopServerUpdates"].exists)
        start.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        capture("EnableUpdates-en")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["serverDenied"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.navigationBars["Lab VM"].exists)
        XCTAssertFalse(app.buttons["serverVM-vm:test"].exists)
        XCTAssertTrue(app.staticTexts["serverUpdating"].exists)
        app.tabBars.buttons["Overview"].tap()
        XCTAssertTrue(app.staticTexts["serverSpace"].label.contains("1 TB"))
        capture("AutomaticRead-en")
        app.buttons["stopServerUpdates"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["serverUpdating"].exists)
        start.tap()
        confirm.tap()
        XCTAssertTrue(app.buttons["stopServerUpdates"].waitForExistence(timeout: 5))
        app.buttons["serverDifferent"].tap()
        enterTarget("refresh", in: app)
        loadLocalServer(app)
        XCTAssertTrue(app.staticTexts["serverSpace"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["serverSpace"].label.contains("2 TB"))
        XCTAssertFalse(start.exists)
        XCTAssertFalse(app.buttons["stopServerUpdates"].exists)
        XCTAssertFalse(app.staticTexts["serverUpdating"].exists)
    }

    func testAutomaticRefreshMarksOldDataRetriesAndDiscardsOnBackground() {
        let app = savedRefreshSession("pulse")
        let start = app.buttons["startServerUpdates"]
        guard start.waitForExistence(timeout: 4) else { XCTFail("No foreground updates"); return }
        start.tap()
        app.alerts.buttons["Start automatic refresh"].tap()
        let stale = app.staticTexts["serverStale"]
        XCTAssertTrue(stale.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Lab VM"].exists)
        XCTAssertTrue(app.staticTexts["lastGoodRead"].exists)
        capture("UpdatesStale-en")
        XCTAssertTrue(stale.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["serverUpdating"].exists)
        app.tabBars.buttons["Overview"].tap()
        XCTAssertTrue(app.staticTexts["serverSpace"].label.contains("1 TB"))
        app.buttons["serverRefresh"].tap()
        XCTAssertTrue(app.buttons["stopServerUpdates"].waitForExistence(timeout: 4))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["stopServerUpdates"].exists)
        XCTAssertFalse(app.staticTexts["serverSpace"].exists)
        XCTAssertFalse(stale.exists)
    }

    func testSavedRefreshFromDetailReplacesDataAndRechecksPermissions() {
        let app = savedRefreshSession("refresh")
        let refresh = app.buttons["serverRefresh"]
        guard refresh.waitForExistence(timeout: 4) else { XCTFail("Missing refresh in detail"); return }
        capture("RefreshDetail-en")
        refresh.tap()
        let space = app.staticTexts["serverSpace"]
        XCTAssertTrue(space.waitForExistence(timeout: 6))
        XCTAssertTrue(space.label.contains("1 TB"))
        XCTAssertTrue(app.tabBars.buttons["Overview"].isSelected)
        XCTAssertFalse(app.staticTexts["profileSaved"].exists)
        XCTAssertEqual(app.staticTexts["activeProfile"].label, "Office")
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        capture("Refreshed-en")
        app.tabBars.buttons["VMs"].tap()
        XCTAssertTrue(app.staticTexts["serverDenied"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Lab VM"].exists)
        XCTAssertFalse(app.buttons["serverVM-vm:test"].exists)
        capture("RefreshRights-en")
        app.buttons["serverDifferent"].tap()
        enterTarget("refresh", in: app)
        loadLocalServer(app)
        XCTAssertTrue(space.waitForExistence(timeout: 5))
        XCTAssertTrue(space.label.contains("2 TB"))
        XCTAssertFalse(refresh.exists)
        XCTAssertFalse(app.staticTexts["activeProfile"].exists)
    }

    func testSavedRefreshCancellationAndBackgroundNeverReopenDetail() {
        let app = savedRefreshSession("pause")
        let refresh = app.buttons["serverRefresh"]
        guard refresh.waitForExistence(timeout: 4) else { XCTFail("Missing refresh in detail"); return }
        refresh.tap()
        let cancel = app.buttons["serverCancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Lab VM"].exists)
        XCTAssertFalse(app.tabBars.buttons["VMs"].exists)
        capture("Refreshing-en")
        cancel.tap()
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["readSaved"].exists)
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        app.buttons["serverProbe"].tap()
        app.buttons["readSaved"].tap()
        XCTAssertTrue(refresh.waitForExistence(timeout: 6))
        refresh.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.navigationBars["Lab VM"].exists)
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        XCTAssertFalse(app.buttons["readSaved"].exists)
        XCTAssertFalse(refresh.exists)
    }

    func testSavedKeyReplacementNeedsFreshConfirmationAndLeavesOneProfile() {
        let app = startLocalServer()
        enterTarget("lab", in: app)
        let key = app.secureTextFields["serverKey"]
        key.tap()
        key.typeText("synthetic\n")
        tapSetting("saveServer", in: app)
        app.alerts.textFields.firstMatch.typeText("Office")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 5))
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        app.buttons["chooseProfile"].tap()
        app.buttons["serverProbe"].tap()
        app.buttons["replaceKey"].tap()
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        let replace = app.buttons["confirmReplacement"]
        XCTAssertFalse(replace.isEnabled)
        XCTAssertFalse(app.buttons["readSaved"].exists)
        key.tap()
        key.typeText("synthetic\n")
        replace.tap()
        capture("ReplaceKey-en")
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(replace.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(app.staticTexts["profileSaved"].exists)
        replace.tap()
        app.alerts.buttons["Replace"].tap()
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForExistence(timeout: 5))
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        XCTAssertTrue(app.buttons["chooseProfile"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons.matching(identifier: "chooseProfile").count, 1)
        app.buttons["removeProfile"].tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(app.staticTexts["emptyProfiles"].waitForExistence(timeout: 5))
    }

    func testDeniedProfileAndGuestNeverLeaveSavedCredentials() {
        let app = startLocalServer()
        enterTarget("denied", in: app)
        let key = app.secureTextFields["serverKey"]
        key.tap()
        key.typeText("synthetic\n")
        tapSetting("saveServer", in: app)
        app.alerts.textFields.firstMatch.typeText("Rejected")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["serverFailure"].waitForExistence(timeout: 5))
        tapSetting("serverDifferent", in: app)
        enterTarget("lab", in: app)
        loadLocalServer(app)
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 5))
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        XCTAssertTrue(app.staticTexts["emptyProfiles"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chooseProfile"].exists)
    }

    private func localHTTP(_ language: String = "en", ip: String = "192.168.10.17") -> XCUIApplication {
        let app = startLocalServer(language)
        let field = app.textFields["serverAddress"]
        field.tap()
        field.typeText("http://" + ip + ":8080\n")
        app.buttons["serverNext"].tap()
        return app
    }

    func testHTTPMenuManualRefreshRequiresConsentAndEndsOnSwitch() {
        let app = startLocalServer()
        XCTAssertFalse(app.buttons["chooseHTTP"].exists)
        capture("LocalOptions-en")
        let field = app.textFields["serverAddress"]
        field.tap()
        field.typeText("192.168.10.17:8080\n")
        app.buttons["serverNext"].tap()
        XCTAssertTrue(app.buttons["lanProbe"].waitForExistence(timeout: 4))
        app.buttons["lanProbe"].tap()
        let key = app.secureTextFields["lanKey"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
        key.typeText("synthetic\n")
        tapSetting("lanSession", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("192.168.10.17:8080") })
        capture("LocalSession-en")
        alert.buttons["Start session"].tap()
        let refresh = app.buttons["serverRefresh"]
        XCTAssertTrue(refresh.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Unencrypted HTTP"].exists)
        XCTAssertFalse(app.buttons["startServerUpdates"].exists)
        refresh.tap()
        alert.buttons["Cancel"].tap()
        refresh.tap()
        alert.buttons["Read again"].tap()
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 5))
        app.buttons["serverDifferent"].tap()
        XCTAssertTrue(app.buttons["openProfiles"].waitForExistence(timeout: 5))
        XCTAssertFalse(key.exists)
        XCTAssertFalse(refresh.exists)
        app.buttons["openProfiles"].tap()
        XCTAssertTrue(app.staticTexts["emptyProfiles"].waitForExistence(timeout: 5))
    }

    func testLocalTrustOptionalDetailsAndRevokedByNetworkChange() {
        let app = startLocalServer("de")
        let field = app.textFields["serverAddress"]
        field.tap()
        field.typeText("tower.local:5443\n")
        app.buttons["serverNext"].tap()
        guard app.buttons["serverTrust"].waitForExistence(timeout: 5) else {
            XCTFail("Missing automatic local certificate review"); return
        }
        XCTAssertTrue(app.staticTexts["serverTarget"].label.contains("192.168.10.12:5443"))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        app.buttons["certificateDetails"].tap()
        XCTAssertTrue(app.staticTexts["serverFingerprint"].waitForExistence(timeout: 4))
        capture("LocalPin-de")
        tapSetting("serverTrust", in: app)
        let key = app.secureTextFields["serverKey"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["serverLogin"].exists)
        key.tap()
        key.typeText("synthetic\n")
        changeNetworkAfterKeyEntry(in: app)
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 5))
        XCTAssertFalse(key.exists)
        XCTAssertFalse(app.staticTexts["serverName"].exists)
    }

    func testExplicitHTTPSNeverFallsBackToPlaintext() {
        let app = startLocalServer("es")
        let field = app.textFields["serverAddress"]
        field.tap()
        field.typeText("https://192.168.10.17:8080\n")
        app.buttons["serverNext"].tap()
        XCTAssertTrue(app.staticTexts["serverFailure"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["lanProbe"].exists)
        XCTAssertFalse(app.buttons["lanSession"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        capture("LocalInvalid-es")
    }

    func testHTTPRequiresFreshConsentAndLeavesNoProfileOrAutomaticAccess() {
        let app = localHTTP()
        guard app.buttons["lanProbe"].waitForExistence(timeout: 4) else { XCTFail("No private HTTP review"); return }
        XCTAssertFalse(app.secureTextFields["lanKey"].exists)
        XCTAssertTrue(app.staticTexts["lanWarning"].label.contains("unencrypted"))
        XCTAssertEqual(app.staticTexts["lanOrigin"].label, "http://192.168.10.17:8080")
        capture("LocalReview-en")
        app.buttons["lanProbe"].tap()
        let field = app.secureTextFields["lanKey"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["serverLogin"].exists)
        XCTAssertFalse(app.buttons["saveServer"].exists)
        XCTAssertFalse(app.buttons["lanRead"].isEnabled)
        field.tap()
        field.typeText("synthetic\n")
        tapSetting("lanRead", in: app)
        let warning = app.alerts.firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 4))
        XCTAssertTrue(warning.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("192.168.10.17:8080") })
        capture("LocalConsent-en")
        warning.buttons["Cancel"].tap()
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        tapSetting("lanRead", in: app)
        warning.buttons["Send once"].tap()
        XCTAssertTrue(app.staticTexts["serverSpace"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["serverRefresh"].exists)
        XCTAssertFalse(app.buttons["startServerUpdates"].exists)
        XCTAssertEqual(app.staticTexts["activeAddress"].label, "http://192.168.10.17:8080")
        capture("LocalResult-en")
        app.tabBars.buttons["VMs"].tap()
        app.buttons["serverVM-vm:test"].tap()
        XCTAssertTrue(app.navigationBars["Lab VM"].waitForExistence(timeout: 5))
        app.buttons["simulatePathChange"].tap()
        XCTAssertTrue(app.buttons["lanProbe"].waitForExistence(timeout: 5))
        XCTAssertFalse(field.exists)
        XCTAssertFalse(app.navigationBars["Lab VM"].exists)
        app.buttons["lanBack"].tap()
        XCTAssertTrue(app.buttons["openProfiles"].waitForExistence(timeout: 4))
        app.buttons["openProfiles"].tap()
        XCTAssertTrue(app.buttons["closeProfiles"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["chooseProfile"].exists)
    }

    func testHTTPDeniesPublicAndRedirectedDestinationsBeforeKeyEntry() {
        let app = localHTTP(ip: "203.0.113.8")
        XCTAssertTrue(app.staticTexts["serverAddressError"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["lanProbe"].exists)
        XCTAssertFalse(app.secureTextFields["lanKey"].exists)
        app.terminate()
        let redirect = localHTTP("de", ip: "192.168.10.18")
        guard redirect.buttons["lanProbe"].waitForExistence(timeout: 4) else { XCTFail("No private HTTP review"); return }
        XCTAssertTrue(redirect.staticTexts["lanWarning"].label.contains("unverschlüsselt"))
        redirect.buttons["lanProbe"].tap()
        XCTAssertTrue(redirect.staticTexts["lanFailure"].waitForExistence(timeout: 5))
        XCTAssertFalse(redirect.secureTextFields["lanKey"].exists)
        XCTAssertFalse(redirect.buttons["serverTrust"].exists)
        capture("LocalRedirect-de")
    }

    func testHTTPBackgroundDiscardsPendingConsentAndKey() {
        let app = localHTTP("es")
        guard app.buttons["lanProbe"].waitForExistence(timeout: 4) else { XCTFail("No private HTTP review"); return }
        XCTAssertTrue(app.staticTexts["lanWarning"].label.contains("sin cifrar"))
        app.buttons["lanProbe"].tap()
        let field = app.secureTextFields["lanKey"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("synthetic\n")
        tapSetting("lanRead", in: app)
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 4))
        capture("LocalConsent-es")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(field.exists)
        XCTAssertFalse(app.buttons["lanRead"].exists)
    }

    func testServerRejectsHTTPBeforeKeyEntryAndKeepsDemoIndependent() {
        let app = startLocalServer()
        let field = app.textFields["serverAddress"]
        field.tap()
        field.typeText("http://lab.invalid\n")
        app.buttons["serverNext"].tap()
        XCTAssertTrue(app.staticTexts["serverAddressError"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        capture("ServerInvalid-en")
        app.buttons["serverClose"].tap()
        app.buttons["openDemo"].tap()
        XCTAssertTrue(app.buttons["demoMenu"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["demoMenu"].label, "Demo-Tower")
        XCTAssertFalse(app.staticTexts["serverName"].exists)
    }

    func testServerSummaryUsesWireDataAndClearsOnBackground() {
        let app = startLocalServer("de")
        enterTarget("lab", in: app)
        capture("ServerTarget-de")
        loadLocalServer(app)
        let name = app.staticTexts["serverName"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        XCTAssertEqual(name.label, "Test Lab")
        XCTAssertTrue(app.staticTexts["serverSpace"].label.contains("2 TB"))
        XCTAssertFalse(app.buttons["demoMenu"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        capture("ServerResult-de")
        let tabs = app.tabBars.buttons
        XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.label), ["Übersicht", "Speicher", "Container", "VMs", "Verwaltung"])
        tabs["Container"].tap()
        XCTAssertTrue(app.staticTexts["serverDenied"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["checkUpdates"].exists)
        tabs["VMs"].tap()
        XCTAssertTrue(app.buttons["serverVM-vm:test"].waitForExistence(timeout: 4))
        app.buttons["serverVM-vm:test"].tap()
        XCTAssertTrue(app.navigationBars["Lab VM"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["vmPower-vm:test"].exists)
        capture("ServerSections-de")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 6))
        XCTAssertFalse(name.exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
    }

    func testServerStorageAndSharesWithDemoIDsCannotOpenSampleData() {
        let app = startLocalServer()
        enterTarget("dashboard", in: app)
        loadLocalServer(app)
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["serverName"].label, "Lab North")
        XCTAssertFalse(app.buttons["openForecast-cache"].exists)
        XCTAssertFalse(app.buttons["openForecast-array"].exists)
        capture("Dashboard-en")
        app.buttons["viewStorage"].tap()
        let disk = app.buttons["drive-disk3"]
        XCTAssertTrue(disk.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["parity-history"].exists)
        XCTAssertFalse(app.staticTexts["forecast-array"].exists)
        XCTAssertFalse(app.buttons["serverParityHistory"].exists)
        capture("Array-en")
        disk.tap()
        XCTAssertTrue(app.navigationBars["disk3"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["smart-report"].exists)
        XCTAssertFalse(app.staticTexts["Demo · Read only"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["storagePools"].tap()
        XCTAssertTrue(app.buttons["drive-lab-cache"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["forecast-cache"].exists)
        app.buttons["storageShares"].tap()
        app.buttons["share-s3"].tap()
        XCTAssertTrue(app.navigationBars["media"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.descendants(matching: .any)["usedShare"].exists)
        XCTAssertFalse(app.buttons["sampleFiles"].exists)
        XCTAssertFalse(app.staticTexts["Demo · Read only"].exists)
        capture("Share-en")
        app.tabBars.buttons["Overview"].tap()
        app.buttons["viewStorage"].tap()
        XCTAssertTrue(disk.waitForExistence(timeout: 4))
        XCTAssertFalse(app.navigationBars["media"].exists)
    }

    func testServerReadOnlyServiceRoutesAndSwitchDiscardOldDetails() {
        let app = startLocalServer()
        enterTarget("dashboard", in: app)
        loadLocalServer(app)
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs["Containers"].waitForExistence(timeout: 5))
        tabs["Containers"].tap()
        let item = app.buttons["serverContainer-docker:1"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["checkUpdates"].exists)
        XCTAssertFalse(app.buttons["updateAll"].exists)
        capture("Containers-en")
        let stopped = app.buttons["serverContainer-docker:2"]
        XCTAssertTrue(stopped.exists)
        let search = app.textFields["serverSearch"]
        search.tap()
        search.typeText("NOTES")
        XCTAssertTrue(stopped.waitForNonExistence(timeout: 4))
        item.tap()
        XCTAssertTrue(app.staticTexts["lab/image:v3"].waitForExistence(timeout: 5))
        for id in ["logs", "pin", "measure"] { XCTAssertFalse(app.buttons[id].exists) }
        XCTAssertFalse(app.buttons["updateOne"].exists)
        tabs["VMs"].tap()
        app.buttons["serverVM-vm:1"].tap()
        XCTAssertTrue(app.navigationBars["Lab Guest"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["vmPower-vm:1"].exists)
        tabs["Containers"].tap()
        XCTAssertTrue(app.staticTexts["lab/image:v3"].waitForExistence(timeout: 4))
        app.buttons["serverDifferent"].tap()
        enterTarget("lab", in: app)
        loadLocalServer(app)
        XCTAssertTrue(tabs["Overview"].waitForExistence(timeout: 5))
        XCTAssertTrue(tabs["Overview"].isSelected)
        tabs["Containers"].tap()
        XCTAssertTrue(app.staticTexts["serverDenied"].waitForExistence(timeout: 4))
        XCTAssertFalse(item.exists)
        XCTAssertFalse(app.staticTexts["lab/image:v3"].exists)
        tabs["VMs"].tap()
        XCTAssertFalse(app.navigationBars["Lab Guest"].exists)
        XCTAssertTrue(app.buttons["serverVM-vm:test"].exists)
    }

    func testServerHiddenTabsApplyOnlyToCurrentRead() {
        let app = startLocalServer()
        enterTarget("dashboard", in: app)
        loadLocalServer(app)
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs["Overview"].waitForExistence(timeout: 5))
        app.buttons["serverTabs"].tap()
        flipSwitch("tab-storage", in: app)
        flipSwitch("tab-machines", in: app)
        app.buttons["done"].tap()
        XCTAssertFalse(tabs["Storage"].exists)
        XCTAssertFalse(tabs["VMs"].exists)
        app.buttons["viewStorage"].tap()
        XCTAssertTrue(tabs["Storage"].waitForExistence(timeout: 4))
        XCTAssertTrue(tabs["Storage"].isSelected)
        tabs["Overview"].tap()
        XCTAssertFalse(tabs["Storage"].exists)
        app.buttons["serverDifferent"].tap()
        enterTarget("lab", in: app)
        loadLocalServer(app)
        XCTAssertTrue(tabs["VMs"].waitForExistence(timeout: 5))
        XCTAssertTrue(tabs["Storage"].exists)
        XCTAssertTrue(tabs["Overview"].isSelected)
    }

    func testServerNetworkNoticesAndManagementStayReadOnlyOnPathLoss() {
        let app = startLocalServer()
        enterTarget("dashboard", in: app)
        loadLocalServer(app)
        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs["Manage"].waitForExistence(timeout: 6))
        tabs["Manage"].tap()
        XCTAssertTrue(app.buttons["serverInterfaces"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["managePractice"].exists)
        XCTAssertFalse(app.buttons["managePlugin"].exists)
        capture("Manage-en")
        app.buttons["serverInterfaces"].tap()
        XCTAssertTrue(app.staticTexts["192.0.2.10"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["docker0"].exists)
        let hint = app.staticTexts["rateHint"]
        XCTAssertTrue(hint.waitForExistence(timeout: 3))
        XCTAssertTrue(hint.label.contains("single reading"))
        XCTAssertFalse(hint.label.contains("Start automatic refresh"))
        capture("Network-en")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["serverPower"].tap()
        XCTAssertTrue(app.staticTexts["Lab UPS"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["90 W"].exists)
        XCTAssertFalse(app.staticTexts["Offline sample · Read only"].exists)
        capture("Power-en")
        tabs["Overview"].tap()
        app.buttons["serverAlerts"].tap()
        app.buttons["notice-n1"].tap()
        XCTAssertTrue(app.staticTexts["noticeBody"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["noticeBody"].label, "Laboratory event")
        XCTAssertFalse(app.staticTexts["Demo · Read only"].exists)
        capture("Notice-en")
        app.buttons["simulatePathChange"].tap()
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["noticeBody"].exists)
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(tabs["Manage"].exists)
    }

    func testServerCancellationAndDenialLeaveNoPreviousValue() {
        let app = startLocalServer()
        enterTarget("slow", in: app)
        loadLocalServer(app)
        XCTAssertTrue(app.buttons["serverCancel"].waitForExistence(timeout: 4))
        app.buttons["serverCancel"].tap()
        XCTAssertTrue(app.buttons["serverProbe"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        app.buttons["serverProbe"].tap()
        XCTAssertTrue(app.secureTextFields["serverKey"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
        // The HTTPS scope switch puts the change-address row below the fold on Mini.
        tapSetting("serverDifferent", in: app)
        enterTarget("denied", in: app)
        loadLocalServer(app)
        XCTAssertTrue(app.staticTexts["serverFailure"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
        capture("ServerDenied-en")
        // The permission warning can push the change-address row below the fold.
        tapSetting("serverDifferent", in: app)
        enterTarget("lab", in: app)
        loadLocalServer(app)
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 6))
        app.buttons["serverDifferent"].tap()
        XCTAssertTrue(app.textFields["serverAddress"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["serverName"].exists)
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

    func testMachineCommandsTrackStatusAndRequireConfirmation() {
        let app = start("en", "en_US", "Open demo")
        app.tabBars.buttons["VMs"].tap()
        let power = app.buttons["vmPower-vm:0"]
        let menu = app.buttons["vmMenu-vm:0"]
        let confirm = app.buttons["vmConfirm"]
        func count(_ n: Int) {
            XCTAssertTrue(app.staticTexts["\(n) of 2 running"].waitForExistence(timeout: 5))
        }
        func choose(_ label: String) {
            menu.tap()
            app.buttons[label].tap()
            XCTAssertTrue(confirm.waitForExistence(timeout: 4))
            XCTAssertEqual(app.descendants(matching: .any)["vmTarget"].value as? String, "Home Assistant")
        }
        XCTAssertTrue(power.waitForExistence(timeout: 5))
        XCTAssertEqual(power.label, "Shut down")
        XCTAssertFalse(app.buttons["vmMenu-vm:1"].exists)
        choose("Pause")
        app.buttons["vmCancel"].tap()
        count(1)
        choose("Pause")
        confirm.tap()
        count(0)
        XCTAssertEqual(power.label, "Resume")
        capture("Paused-en")
        app.buttons["vm-vm:0"].tap()
        let status = app.descendants(matching: .any)["vmStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 4))
        XCTAssertEqual(status.value as? String, "Paused")
        app.navigationBars.buttons.firstMatch.tap()
        power.tap()
        confirm.tap()
        count(1)
        choose("Restart")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Restart simulated"].waitForExistence(timeout: 5))
        choose("Force stop")
        confirm.tap()
        count(0)
        XCTAssertFalse(menu.exists)
        XCTAssertEqual(power.label, "Start")
        app.buttons["vmReset"].tap()
        count(1)
        power.tap()
        confirm.tap()
        count(0)
    }

    func testMachineDetailRevertsOnResumeInSpanish() {
        let app = start("es", "es_ES", "Abrir demo")
        app.tabBars.buttons["VM"].tap()
        let power = app.buttons["vmPower-vm:1"]
        XCTAssertTrue(power.waitForExistence(timeout: 5))
        XCTAssertEqual(power.label, "Iniciar")
        XCTAssertEqual(power.value as? String, "Windows 11")
        power.tap()
        app.buttons["vmConfirm"].tap()
        XCTAssertTrue(app.staticTexts["2 de 2 en marcha"].waitForExistence(timeout: 5))
        capture("Running-es")
        app.buttons["vm-vm:1"].tap()
        let status = app.descendants(matching: .any)["vmStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.value as? String, "En ejecución")
        XCUIDevice.shared.press(.home)
        app.activate()
        let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Apagada"), object: status)
        wait(for: [refreshed], timeout: 6)
        capture("Resumed-es")
    }

    func testMachineViaManageResetsOnBackgroundAndSwitch() {
        let app = start("de", "de_DE", "Demo öffnen")
        let tabs = app.tabBars.buttons
        tabs["Verwaltung"].tap()
        tapSetting("manageVMs", in: app)
        let power = app.buttons["vmPower-vm:1"]
        let confirm = app.buttons["vmConfirm"]
        XCTAssertTrue(power.waitForExistence(timeout: 5))
        XCTAssertEqual(power.label, "Starten")
        capture("Machine-de")
        power.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        XCTAssertEqual(app.descendants(matching: .any)["vmTarget"].value as? String, "Windows 11")
        XCTAssertEqual(app.descendants(matching: .any)["vmProfile"].value as? String, "Demo-Tower")
        capture("VMConfirm-de")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(power.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(confirm.exists)
        XCTAssertEqual(power.label, "Starten")
        power.tap()
        confirm.tap()
        XCTAssertTrue(power.wait(for: \.label, toEqual: "Herunterfahren", timeout: 5))
        tabs["Verwaltung"].tap()
        app.buttons["demoMenu"].tap()
        app.buttons["switch-studio"].tap()
        XCTAssertTrue(app.staticTexts["4 TB"].waitForExistence(timeout: 5))
        tabs["VMs"].tap()
        XCTAssertFalse(power.exists)
        XCTAssertFalse(app.buttons["vmReset"].exists)
        tabs["Übersicht"].tap()
        app.buttons["demoMenu"].tap()
        app.buttons["switch-tower"].tap()
        XCTAssertTrue(tabs["VMs"].waitForExistence(timeout: 5))
        tabs["VMs"].tap()
        XCTAssertTrue(power.waitForExistence(timeout: 5))
        XCTAssertEqual(power.label, "Starten")
    }

    func testNativeTabWidthsWithFiveAndFourItemsAtBothTextSizes() {
        for (size, label) in [("L", "Standard"), ("AccessibilityM", "Large")] {
            let app = XCUIApplication()
            app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE",
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
            app.launch()
            app.buttons["openDemo"].tap()
            let tabs = app.tabBars.buttons
            XCTAssertTrue(tabs["Container"].waitForExistence(timeout: 5))
            for count in [5, 4] {
                XCTAssertEqual(tabs.count, count)
                tabs["Container"].tap()
                XCTAssertTrue(app.textFields["containerSearch"].waitForExistence(timeout: 5))
                let frames = tabs.allElementsBoundByIndex.map(\.frame)
                for frame in frames {
                    XCTAssertGreaterThanOrEqual(frame.width, 44)
                    XCTAssertGreaterThanOrEqual(frame.height, 44)
                }
                // UIKit extends accessibility bounds beyond its painted tabs. Check
                // distinct center targets and actual selection, not the AX halos.
                for (left, right) in zip(frames, frames.dropFirst()) {
                    XCTAssertGreaterThanOrEqual(right.midX - left.midX, 44)
                }
                print("Tab geometry", app.frame.width, label, count, frames)
                capture("Tabs\(count)\(label)-de")
                for tab in tabs.allElementsBoundByIndex.reversed() {
                    let name = tab.label
                    tab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                    XCTAssertTrue(tabs[name].wait(for: \.isSelected, toEqual: true, timeout: 4))
                }
                app.buttons["overviewSettings"].tap()
                tapSetting("tabVisibility", in: app)
                flipSwitch("tab-machines", in: app)
                app.buttons["done"].tap()
                XCTAssertTrue(tabs["Container"].wait(for: \.isHittable, toEqual: true, timeout: 5))
            }
            app.terminate()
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
        XCTAssertEqual(version.value as? String, "Raidboard 1.0.0 (37)")
        capture("About-de")
        tapSetting("settingsCredits", in: app)
        XCTAssertTrue(app.staticTexts["Raidboard · © 2026 Philipp Niebler"].waitForExistence(timeout: 5))
        tapSetting("openLicenses", in: app)
        for id in ["licenseGPL", "licenseTerms"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 4))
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
