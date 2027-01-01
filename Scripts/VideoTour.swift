import XCTest
@MainActor final class VideoTour: XCTestCase {
    private var app = XCUIApplication()
    private func rest(_ s: Double = 2.5) { Thread.sleep(forTimeInterval: s) }
    private func tap(_ id: String) { let b = app.buttons[id].firstMatch; _ = b.wait(for: \.isHittable, toEqual: true, timeout: 8); b.tap() }
    private func sign() { tap("sshTrust"); let p = app.secureTextFields["sshPassword"]; _ = p.waitForExistence(timeout: 5); p.tap(); p.typeText("right\n") }
    private func close() { rest(1); app.navigationBars.buttons.firstMatch.tap(); rest(1) }
    func testReview() {
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-RBOfflineServer", "-RBSampleTools", "-RBStoreSamples", "-theme", "light"]
        app.launchEnvironment["RBTestProfiles"] = UUID().uuidString
        app.launch(); app.buttons["openServer"].tap()
        let f = app.textFields["serverAddress"]; _ = f.waitForExistence(timeout: 5); f.tap(); f.typeText("https://dashboard.invalid\n")
        for s in ["serverNext", "serverProbe", "serverLogin", "offlineGrant"] { tap(s) }
        _ = app.buttons["tab-containers"].waitForExistence(timeout: 12); rest(12)
        print("VIDEO-START"); rest(3)
        app.swipeUp(velocity: .slow); rest(2); app.swipeDown(velocity: .slow); rest(1)
        tap("tab-storage"); rest(3); tap("tab-containers"); rest(3)
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'serverContainer-'")).firstMatch.tap(); rest(2)
        let restart = app.buttons["action-ContainerRestart"]; if restart.waitForExistence(timeout: 3) { restart.tap(); rest(3); app.buttons["cancelAction"].tap(); rest(1) }
        for _ in 0..<4 where !(app.buttons["fullLog"].exists && app.buttons["fullLog"].frame.maxY < app.frame.maxY - 110) { app.swipeUp(velocity: .slow) }
        rest(1); tap("fullLog"); rest(1.5); sign(); _ = app.staticTexts["logCount"].waitForExistence(timeout: 6); rest(2)
        app.segmentedControls.buttons.element(boundBy: 1).tap(); rest(2.5); close()
        tap("tab-manage"); rest(2.5); tap("manageHistory"); rest(3); close()
        tap("manageFiles"); rest(1); sign(); _ = app.buttons["file-media"].waitForExistence(timeout: 6); rest(2); tap("file-media"); rest(3)
        app.navigationBars.buttons.firstMatch.tap(); rest(1); app.navigationBars.buttons.firstMatch.tap(); rest(1.5)
        tap("manageTerminal"); rest(1); sign(); rest(2); app.typeText("ls\n"); rest(3)
        print("VIDEO-END")
    }
}
