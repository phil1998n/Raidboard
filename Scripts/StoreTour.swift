import XCTest
@MainActor final class StoreTour: XCTestCase {
    private var app = XCUIApplication()
    private func shot(_ n: String) { Thread.sleep(forTimeInterval: 1.2); let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = n; a.lifetime = .keepAlways; add(a) }
    private func tap(_ id: String) { let b = app.buttons[id].firstMatch; _ = b.wait(for: \.isHittable, toEqual: true, timeout: 8); b.tap() }
    private func sign() { tap("sshTrust"); let p = app.secureTextFields["sshPassword"]; _ = p.waitForExistence(timeout: 5); p.tap(); p.typeText("right\n") }
    private func start(_ lang: String, _ theme: String) {
        app.launchArguments = ["-AppleLanguages", "(\(lang))", "-AppleLocale", lang == "en" ? "en_US" : "\(lang)_\(lang.uppercased())", "-RBOfflineServer", "-RBSampleTools", "-RBStoreSamples", "-theme", theme]
        app.launchEnvironment["RBTestProfiles"] = UUID().uuidString
        app.launch(); app.buttons["openServer"].tap()
        let f = app.textFields["serverAddress"]; _ = f.waitForExistence(timeout: 5); f.tap(); f.typeText("https://dashboard.invalid\n")
        for s in ["serverNext", "serverProbe", "serverLogin", "offlineGrant"] { tap(s) }
        _ = app.buttons["tab-containers"].waitForExistence(timeout: 12); Thread.sleep(forTimeInterval: 12)
    }
    private func tour(_ lang: String, _ theme: String = "light") {
        start(lang, theme)
        shot("\(lang)-1-overview"); tap("tab-storage"); shot("\(lang)-2-storage"); tap("tab-containers"); shot("\(lang)-3-containers")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'serverContainer-'")).firstMatch.tap()
        for _ in 0..<4 where !(app.buttons["fullLog"].exists && app.buttons["fullLog"].frame.maxY < app.frame.maxY - 110) { app.swipeUp(velocity: .slow) }
        tap("fullLog"); sign(); _ = app.staticTexts["logCount"].waitForExistence(timeout: 6); shot("\(lang)-6-log")
        app.navigationBars.buttons.firstMatch.tap(); tap("tab-manage"); tap("manageHistory"); shot("\(lang)-5-history")
        app.navigationBars.buttons.firstMatch.tap(); tap("manageFiles"); sign()
        let media = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'media'")).firstMatch
        _ = media.waitForExistence(timeout: 6); media.tap(); shot("\(lang)-4-files")
    }
    func testDe() { tour("de") }
    func testEn() { tour("en") }
    func testEs() { tour("es") }
}
