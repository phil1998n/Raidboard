// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

// Copied into an isolated test project by loopback.py. Never runs as part of the demo.
import XCTest
import Network

@MainActor
final class LoopbackFlow: XCTestCase {
    // Record default path events without collecting addresses or interface names.
    // The test app itself watches the loopback interface in this build only.
    override func setUp() {
        super.setUp()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { _ in print("Default path event in loopback harness") }
        monitor.start(queue: DispatchQueue(label: "Raidboard.LabReference"))
        addTeardownBlock { monitor.cancel() }
    }

    func testInformedHTTPRefreshRechecksWithoutCredentialsAndNeedsNewConsent() {
        let app = check("REPEAT_PORT", local: true)
        readSession(app)
        refreshSession(app)
        XCTAssertTrue(app.staticTexts["activeAddress"].label.hasPrefix("http://"))
        XCTAssertTrue(app.staticTexts["Unencrypted HTTP"].exists)
    }

    private func readSession(_ app: XCUIApplication) {
        let field = app.secureTextFields["lanKey"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("synthetic\n")
        let start = app.buttons["lanSession"]
        XCTAssertTrue(start.waitForExistence(timeout: 3))
        if !start.isHittable { app.swipeUp() }
        start.tap()
        app.alerts.buttons["Start session"].tap()
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["serverName"].label, "Loopback Lab")
        XCTAssertFalse(app.buttons["startServerUpdates"].exists)
    }

    private func refreshSession(_ app: XCUIApplication) {
        let space = app.staticTexts["serverSpace"]
        let original = space.label
        app.buttons["serverRefresh"].tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertEqual(space.label, original)
        app.buttons["serverRefresh"].tap()
        app.alerts.buttons["Read again"].tap()
        let changed = NSPredicate(format: "exists == true AND label != %@", original)
        let result = XCTNSPredicateExpectation(predicate: changed, object: space)
        XCTAssertEqual(XCTWaiter.wait(for: [result], timeout: 10), .completed)
    }

    func testLongDNSOnlyCertificateDiscoveredSavedAndReadAfterRelaunch() {
        let app = check("DIRECT_PORT", pinned: true, discover: true)
        let trust = app.buttons["serverTrust"]
        XCTAssertTrue(trust.waitForExistence(timeout: 10))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(app.textFields["lanDigest"].exists)
        app.buttons["certificateDetails"].tap()
        let label = app.staticTexts["serverFingerprint"]
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        XCTAssertEqual(label.label.replacingOccurrences(of: ":", with: "").lowercased(), "DIRECT_DIGEST")
        if !trust.isHittable { app.swipeUp() }
        trust.tap()
        let key = app.secureTextFields["serverKey"]
        XCTAssertTrue(key.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["serverLogin"].exists)
        key.tap()
        key.typeText("synthetic\n")
        let save = app.buttons["saveServer"]
        for _ in 0..<3 where !save.isHittable { app.swipeUp() }
        save.tap()
        app.alerts.textFields.firstMatch.typeText("Loopback")
        app.alerts.buttons["Save"].tap()
        let result = app.staticTexts["serverName"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertEqual(result.label, "Loopback Lab")
        XCTAssertTrue(app.staticTexts["profileSaved"].exists)
        app.terminate()
        app.launch()
        app.buttons["openServer"].tap()
        app.buttons["openProfiles"].tap()
        app.buttons["chooseProfile"].tap()
        app.buttons["serverProbe"].tap()
        let saved = app.buttons["readSaved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
        XCTAssertFalse(trust.exists)
        XCTAssertFalse(key.exists)
        saved.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertEqual(result.label, "Loopback Lab")
        XCTAssertTrue(app.buttons["startServerUpdates"].exists)
    }

    func testChangeAfterLocalApprovalStopsBeforeCredentialOrSecondProbe() {
        let app = check("SWAP_PORT", pinned: true)
        let trust = app.buttons["serverTrust"]
        XCTAssertTrue(trust.waitForExistence(timeout: 8))
        trust.tap()
        XCTAssertTrue(app.staticTexts["serverChanged"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["connectionStage"].label, "TLS-CERT")
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
    }

    func testLongClientOnlyUsageCannotBeAuthorizedByFingerprint() {
        let app = check("CLIENT_PORT", pinned: true)
        let failure = app.staticTexts["serverFailure"]
        XCTAssertTrue(failure.waitForExistence(timeout: 10))
        XCTAssertTrue(failure.label.contains("server authentication"), failure.label)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(app.buttons["serverTrust"].exists)
    }

    func testExactPinNeverFollowsRedirectToHTTPOrDNS() {
        let app = check("REDIRECT_TLS_PORT", pinned: true)
        XCTAssertTrue(app.staticTexts["serverFailure"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(app.buttons["serverTrust"].exists)
    }

    func testViewerLoginRequiresTheExactReviewedHomeCertificate() {
        tryViewer("HOME_LOGIN_PORT")
    }

    private func webLogin(_ port: String) -> XCUIApplication {
        let app = check(port, pinned: true)
        XCTAssertTrue(app.buttons["serverTrust"].waitForExistence(timeout: 8))
        app.buttons["serverTrust"].tap()
        XCTAssertTrue(app.buttons["serverLogin"].waitForExistence(timeout: 8))
        app.buttons["serverLogin"].tap()
        let title = app.staticTexts["loginOrigin"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "https://127.0.0.1:" + port)
        app.buttons["Open Unraid sign-in"].tap()
        let wrong = app.webViews.buttons["Try wrong password"]
        XCTAssertTrue(wrong.waitForExistence(timeout: 10))
        wrong.tap()
        let retry = app.webViews.buttons["Try login again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        XCTAssertFalse(app.webViews.buttons["Allow lab read"].exists)
        retry.tap()
        return app
    }

    func testProtectedWebPagesUseThePinnedOriginAndDiscardCookies() {
        let app = check("ADMIN_PORT", pinned: true)
        XCTAssertTrue(app.buttons["serverTrust"].waitForExistence(timeout: 8))
        app.buttons["serverTrust"].tap()
        let field = app.secureTextFields["serverKey"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("synthetic\n")
        app.buttons["connectServer"].tap()
        let manage = app.tabBars.buttons["Manage"]
        XCTAssertTrue(manage.waitForExistence(timeout: 12))
        manage.tap()
        let pages = app.buttons["serverWebPages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
        pages.tap()
        let dashboard = app.buttons["admin-Dashboard"]
        for pass in 0..<2 {
            XCTAssertTrue(dashboard.waitForExistence(timeout: 6))
            dashboard.tap()
            let tools = app.webViews.links["Local settings"]
            guard tools.waitForExistence(timeout: 10) else {
                let denied = app.staticTexts["adminDenied"].exists
                let error = app.staticTexts["adminWebError"].exists
                let open = app.webViews.firstMatch.exists
                XCTFail("WebGUI pass \(pass) denied=\(denied) error=\(error) web=\(open)")
                return
            }
            tools.tap()
            let leave = app.webViews.links["Change port"]
            XCTAssertTrue(leave.waitForExistence(timeout: 8))
            if pass == 1 {
                leave.tap()
                XCTAssertTrue(app.staticTexts["adminWebError"].waitForExistence(timeout: 6))
                XCTAssertFalse(app.webViews.firstMatch.exists)
            }
            app.buttons["closeAdmin"].tap()
        }
        app.buttons["closeAdminPages"].tap()
        app.terminate()
    }

    func testLiveDockerStatsAndOneConfirmedRestart() {
        let app = check("CONTAINER_PORT", pinned: true)
        XCTAssertTrue(app.buttons["serverTrust"].waitForExistence(timeout: 8))
        app.buttons["serverTrust"].tap()
        let field = app.secureTextFields["serverKey"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("synthetic\n")
        app.buttons["connectServer"].tap()
        let containers = app.buttons["tab-containers"]
        XCTAssertTrue(containers.waitForExistence(timeout: 12))
        containers.tap()
        let row = app.buttons["serverContainer-docker:001122334455667788"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let cpu = app.staticTexts["containerCPU"]
        XCTAssertTrue(cpu.waitForExistence(timeout: 12))
        XCTAssertEqual(cpu.label, "7.3 %")
        XCTAssertEqual(app.staticTexts["containerRAM"].label, "105 MB")
        let restart = app.buttons["action-ContainerRestart"]
        restart.tap()
        XCTAssertTrue(app.buttons["cancelAction"].waitForExistence(timeout: 5))
        app.buttons["cancelAction"].tap()
        XCTAssertTrue(restart.wait(for: \.isHittable, toEqual: true, timeout: 5))
        restart.tap()
        XCTAssertTrue(app.buttons["confirmAction"].waitForExistence(timeout: 5))
        app.buttons["confirmAction"].tap()
        XCTAssertTrue(app.staticTexts["actionResult"].waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["actionResult"].label, "Action completed")
        XCTAssertTrue(app.staticTexts["Up 3 seconds"].waitForExistence(timeout: 6))
        XCTAssertTrue(restart.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        app.terminate()
    }

    func testLoginRedirectCannotLoop() {
        let app = webLogin("CYCLE_LOGIN_PORT")
        XCTAssertTrue(app.webViews.staticTexts["Dashboard without approval"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.webViews.buttons["Allow lab read"].exists)
        app.buttons["cancelLogin"].tap()
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
    }

    func testLoginRejectsOtherPortBeforeApproval() {
        let app = webLogin("FOREIGN_LOGIN_PORT")
        XCTAssertTrue(app.staticTexts["connectionStage"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.buttons["serverRead"].isEnabled)
    }

    func testLoginRedirectResumesOnlyAfterSuccessOnSameOrigin() {
        let app = webLogin("LOGIN_FLOW_PORT")
        let approval = app.webViews.buttons["Allow lab read"]
        XCTAssertTrue(approval.waitForExistence(timeout: 8))
        approval.tap()
        let name = app.staticTexts["serverName"]
        XCTAssertTrue(name.waitForExistence(timeout: 12))
        XCTAssertEqual(name.label, "Loopback Lab")
        XCTAssertFalse(app.buttons["serverRead"].exists)
        XCTAssertFalse(app.buttons["serverClose"].exists)
        XCTAssertTrue(app.buttons["serverSwitcher"].exists)
        XCTAssertEqual(app.staticTexts["serverSpace"].label, "9.2 TB")
        // The first timer pass and its next system tick use the saved pin.
        let updated = app.staticTexts.matching(NSPredicate(format: "label == %@", "53 %")).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 18))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["lastReadFree"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts["lastReadFree"].label, "9.2 TB")
        XCTAssertTrue(app.staticTexts["serverStale"].exists)
        XCTAssertTrue(name.waitForExistence(timeout: 14))
        XCTAssertEqual(name.label, "Loopback Lab")
        XCTAssertFalse(app.buttons["openServer"].exists)
        XCTAssertFalse(app.buttons["readSaved"].exists)
        XCTAssertFalse(app.staticTexts["serverStale"].exists)
        app.terminate()
    }

    func testCenturyDNSOnlyNoEKUAndAnonymousUnauthorizedBeforeViewerGrant() {
        tryViewer("LEGACY_PORT")
    }

    private func tryViewer(_ port: String) {
        let app = check(port, pinned: true)
        let trust = app.buttons["serverTrust"]
        XCTAssertTrue(trust.waitForExistence(timeout: 8))
        trust.tap()
        if port == "LEGACY_PORT" {
            let toggle = app.switches["allowControl"].firstMatch
            XCTAssertEqual(toggle.value as? String, "1")
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
            XCTAssertEqual(toggle.value as? String, "0")
        }
        let login = app.buttons["serverLogin"]
        XCTAssertTrue(login.waitForExistence(timeout: 8))
        login.tap()
        app.buttons["Open Unraid sign-in"].tap()
        let approval = app.webViews.buttons["Allow lab read"]
        XCTAssertTrue(approval.waitForExistence(timeout: 10))
        approval.tap()
        let read = app.buttons["serverRead"]
        XCTAssertTrue(read.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        read.tap()
        let result = app.staticTexts["serverName"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertEqual(result.label, "Loopback Lab")
    }

    func testBareAddressDetectsOnlyHTTPAndWaitsForConsent() {
        let app = check("AUTO_HTTP_PORT", local: true, bare: true)
        let entry = app.secureTextFields["lanKey"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["lanWarning"].label.contains("unencrypted"))
        entry.tap()
        entry.typeText("synthetic\n")
        app.buttons["lanRead"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 4))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertFalse(app.staticTexts["serverName"].exists)
        app.buttons["lanRead"].tap()
        app.alerts.buttons["Send once"].tap()
        XCTAssertTrue(app.staticTexts["serverName"].waitForExistence(timeout: 10))
    }

    func testDirectHTTP() {
        let app = check("PLAIN_PORT", local: true)
        let field = app.secureTextFields["lanKey"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("synthetic\n")
        app.buttons["lanRead"].tap()
        app.alerts.buttons["Send once"].tap()
        let result = app.staticTexts["serverName"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertEqual(result.label, "Loopback Lab")
        XCTAssertFalse(app.buttons["startServerUpdates"].exists)
        XCTAssertFalse(app.buttons["serverRefresh"].exists)
    }

    func testDirectExpiredConnectionDoesNotReconnect() {
        let app = check("DROPPED_PORT", local: true)
        let field = app.secureTextFields["lanKey"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("synthetic\n")
        app.buttons["lanRead"].tap()
        app.alerts.buttons["Send once"].tap()
        XCTAssertTrue(app.staticTexts["lanFailure"].waitForExistence(timeout: 8))
        XCTAssertFalse(field.exists)
        XCTAssertFalse(app.staticTexts["serverName"].exists)
    }

    func testDirectRedirect() {
        let app = check("REFUSE_PORT", local: true)
        XCTAssertTrue(app.staticTexts["lanFailure"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.secureTextFields["lanKey"].exists)
    }

    func testUnknownIssuerNeverUnlocksCredentialsOrSendsGraphQL() {
        let app = check("ISSUER_PORT", expectFailure: true)
        let failure = app.staticTexts["serverFailure"]
        XCTAssertTrue(failure.waitForExistence(timeout: 10))
        XCTAssertTrue(failure.label.contains("certificate chain"))
        XCTAssertFalse(failure.label.contains("67901"))
        XCTAssertFalse(app.buttons["serverTrust"].exists)
        XCTAssertFalse(app.buttons["serverLogin"].exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertFalse(app.buttons["lanProbe"].exists)
    }

    private func check(_ port: String, local: Bool = false, expectFailure: Bool = false, pinned: Bool = false, discover: Bool = false, bare: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        // A per-launch argument domain takes precedence over saved preferences.
        // Never visit another simulator profile's Keychain service.
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                               "-serverProfileNamespace", UUID().uuidString, "-RBManualSession"]
        if ["LOGIN_FLOW_PORT", "CONTAINER_PORT", "ADMIN_PORT"].contains(port) { app.launchArguments.removeAll { $0 == "-RBManualSession" } }
        if local || pinned { app.launchEnvironment["RBLoopbackPort"] = port }
        if discover { app.launchEnvironment["RBLabDiscovery"] = "1" }
        app.launch()
        app.buttons["openServer"].tap()
        if discover {
            app.buttons["findServer"].tap()
            let suggestion = app.buttons["suggestServer"]
            XCTAssertTrue(suggestion.waitForExistence(timeout: 8))
            XCTAssertTrue(suggestion.label.contains("https://127.0.0.1:" + port))
            suggestion.tap()
            return app
        }
        let field = app.textFields["serverAddress"]
        field.tap()
        field.typeText((bare ? "" : (local ? "http://" : "https://")) + "127.0.0.1:\(port)\n")
        app.buttons["serverNext"].tap()
        if local {
            XCTAssertTrue(app.buttons["lanProbe"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.secureTextFields["lanKey"].exists)
            app.buttons["lanProbe"].tap()
            return app
        }
        if pinned { return app }
        app.buttons["serverProbe"].tap()
        if expectFailure { return app }
        let digest = app.staticTexts["serverFingerprint"]
        XCTAssertTrue(digest.waitForExistence(timeout: 10))
        XCTAssertEqual(digest.label, "CERT_DIGEST")
        app.buttons["serverCompared"].tap()
        app.buttons["serverTrust"].tap()
        XCTAssertTrue(app.buttons["serverLogin"].waitForExistence(timeout: 8))
        return app
    }

    func testRotationAfterProbeDoesNotSendTheKey() {
        let app = check("ROTATION_PORT")
        let key = app.secureTextFields["serverKey"]
        key.tap()
        key.typeText("synthetic\n")
        app.buttons["serverRead"].tap()
        XCTAssertTrue(app.staticTexts["serverChanged"].waitForExistence(timeout: 10))
        XCTAssertFalse(key.exists)
        XCTAssertFalse(app.buttons["serverTrust"].exists)
        XCTAssertFalse(app.staticTexts["serverName"].exists)
    }

    func testControlRequestAndSavedCertificateOnLoopback() {
        let app = check("PORT_NUMBER")
        app.buttons["serverLogin"].tap()
        app.buttons["Open Unraid sign-in"].tap()
        let approval = app.webViews.buttons["Allow lab read"]
        XCTAssertTrue(approval.waitForExistence(timeout: 10))
        approval.tap()
        let read = app.buttons["serverRead"]
        XCTAssertTrue(read.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        let save = app.buttons["saveServer"]
        for _ in 0..<3 where !save.isHittable { app.swipeUp() }
        save.tap()
        app.alerts.textFields.firstMatch.typeText("Loopback")
        app.alerts.buttons["Save"].tap()
        let result = app.staticTexts["serverName"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertEqual(result.label, "Loopback Lab")
        XCTAssertTrue(app.buttons["startServerUpdates"].exists)
        XCTAssertTrue(app.staticTexts["profileSaved"].exists)
        app.buttons["serverRefresh"].tap()
        let digest = app.staticTexts["serverFingerprint"]
        let saved = app.buttons["readSaved"]
        XCTAssertTrue(app.staticTexts["profileSaved"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(digest.exists)
        XCTAssertFalse(saved.exists)
        XCTAssertFalse(app.secureTextFields["serverKey"].exists)
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertEqual(result.label, "Loopback Lab")
        XCTAssertTrue(app.buttons["startServerUpdates"].exists)
        XCTAssertFalse(app.staticTexts["profileSaved"].exists)
        XCTAssertTrue(app.staticTexts["serverSpace"].label.contains("1 TB"))
        app.buttons["serverDifferent"].tap()
        app.buttons["openProfiles"].tap()
        let add = app.buttons["addAlternate"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let field = app.textFields["serverAddress"]
        field.tap()
        field.typeText("https://127.0.0.1:SECOND_PORT\n")
        app.buttons["serverNext"].tap()
        for first in [true, false] {
            if !first { app.buttons["chooseAlternate"].tap() }
            app.buttons["serverProbe"].tap()
            if first {
                XCTAssertTrue(digest.waitForExistence(timeout: 10))
                XCTAssertEqual(digest.label, "SECOND_DIGEST")
                XCTAssertNotEqual(digest.label, "CERT_DIGEST")
                XCTAssertFalse(saved.exists)
                app.buttons["serverCompared"].tap()
                app.buttons["serverTrust"].tap()
                let key = app.secureTextFields["serverKey"]
                XCTAssertTrue(key.waitForExistence(timeout: 8))
                XCTAssertFalse(saved.exists)
                key.tap()
                key.typeText("remote-test\n")
                app.buttons["attachAlternate"].tap()
            } else {
                XCTAssertTrue(saved.waitForExistence(timeout: 8))
                XCTAssertFalse(app.secureTextFields["serverKey"].exists)
                saved.tap()
            }
            XCTAssertTrue(result.waitForExistence(timeout: 10))
            XCTAssertEqual(result.label, "Loopback Lab")
            XCTAssertTrue(app.buttons["startServerUpdates"].exists)
            XCTAssertEqual(app.staticTexts["activeAddress"].label, "https://127.0.0.1:SECOND_PORT")
            app.buttons["serverDifferent"].tap()
            app.buttons["openProfiles"].tap()
            XCTAssertTrue(app.buttons["chooseAlternate"].waitForExistence(timeout: 5))
        }
        // A planned rotation on the second port must never send the previous key.
        for changed in [true, false] {
            app.buttons["chooseAlternate"].tap()
            // The HTTPS lab verifies the complete request sequence. Opening
            // this local summary must add neither a probe nor an API call.
            app.buttons["openLastRead"].tap()
            XCTAssertTrue(app.staticTexts["lastReadUnconfirmed"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["lastReadOrigin"].label, "https://127.0.0.1:SECOND_PORT")
            XCTAssertTrue(app.staticTexts["lastReadFree"].label.contains("1 TB"))
            XCTAssertFalse(saved.exists)
            app.buttons["closeLastRead"].tap()
            XCTAssertFalse(saved.exists)
            app.buttons["serverProbe"].tap()
            let prior = app.staticTexts["previousFingerprint"]
            if changed {
                XCTAssertTrue(prior.waitForExistence(timeout: 8))
                XCTAssertEqual(prior.label, "SECOND_DIGEST")
                XCTAssertTrue(app.staticTexts["serverChanged"].exists)
                app.swipeUp()
                XCTAssertTrue(digest.waitForExistence(timeout: 8))
                XCTAssertEqual(digest.label, "NEW_DIGEST")
                XCTAssertFalse(saved.exists)
                XCTAssertFalse(app.secureTextFields["serverKey"].exists)
                for id in ["serverCompared", "serverTrust"] {
                    let button = app.buttons[id]
                    for _ in 0..<3 where !button.isHittable { app.swipeUp() }
                    button.tap()
                }
                let key = app.secureTextFields["serverKey"]
                XCTAssertTrue(key.waitForExistence(timeout: 8))
                XCTAssertFalse(saved.exists)
                key.tap()
                key.typeText("renewed-test\n")
                app.buttons["saveCertificate"].tap()
            } else {
                XCTAssertTrue(saved.waitForExistence(timeout: 8))
                saved.tap()
            }
            XCTAssertTrue(result.waitForExistence(timeout: 10))
            XCTAssertEqual(result.label, "Loopback Lab")
            XCTAssertTrue(app.buttons["startServerUpdates"].exists)
            XCTAssertEqual(app.staticTexts["activeAddress"].label, "https://127.0.0.1:SECOND_PORT")
            app.buttons["serverDifferent"].tap()
            app.buttons["openProfiles"].tap()
            XCTAssertTrue(app.buttons["chooseAlternate"].waitForExistence(timeout: 5))
        }
        XCTAssertTrue(app.buttons["removeProfile"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "removeProfile").count, 1)
        app.buttons["removeProfile"].tap()
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(app.staticTexts["emptyProfiles"].waitForExistence(timeout: 5))
    }
}
