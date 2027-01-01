// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Observation
import XCTest
@testable import Raidboard

final class AppLanguageTests: XCTestCase {
    private let suite = "AppLanguageTests." + UUID().uuidString
    override func tearDown() { UserDefaults.standard.removePersistentDomain(forName: suite) }

    func testChoiceChangesTextsAtOnceAndIsKept() throws {
        let store = LanguageStore(suite: suite)
        XCTAssertEqual(store.choice, .system)
        for (language, word) in [(AppLanguage.german, "Sprache"), (.spanish, "Idioma"), (.english, "Language")] {
            store.choose(language)
            XCTAssertEqual(store.choice, language)
            XCTAssertEqual(store.bundle.localizedString(forKey: "Language", value: nil, table: nil), word)
            XCTAssertEqual(store.locale.language.languageCode?.identifier, language.rawValue)
            XCTAssertEqual(store.locale.region, Locale.current.region)
            XCTAssertEqual(LanguageStore(suite: suite).choice, language)
        }
        store.choose(.system)
        XCTAssertEqual(store.choice, .system)
        XCTAssertNil(UserDefaults.standard.persistentDomain(forName: suite)?["AppleLanguages"])
    }

    func testLanguageFromTheIPhoneSettingsIsShown() {
        UserDefaults(suiteName: suite)?.set(["es-DE", "en-DE"], forKey: "AppleLanguages")
        XCTAssertEqual(LanguageStore(suite: suite).choice, .spanish)
        UserDefaults(suiteName: suite)?.set(["fr-FR"], forKey: "AppleLanguages")
        XCTAssertEqual(LanguageStore(suite: suite).choice, .system)
    }

    func testReadingATextIsEnoughToFollowAChange() {
        let store = LanguageStore(suite: suite), changed = expectation(description: "changed")
        withObservationTracking { _ = store.bundle } onChange: { changed.fulfill() }
        store.choose(.german)
        wait(for: [changed], timeout: 1)
    }

    func testEveryLicenseIsPartOfTheApp() {
        for (name, type) in [("LICENSE", nil), ("ADDITIONAL-TERMS", "md"), ("InstrumentSans", "txt"), ("ProgramLogos", "txt"),
                             ("libssh2-LICENSE", "txt"), ("OpenSSL-LICENSE", "txt")] as [(String, String?)] {
            let url = Bundle.main.url(forResource: name, withExtension: type)
            let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            XCTAssertGreaterThan(text.count, 500, name)
            // Every word of the license stays, in its order.
            let marks: Set<Substring> = ["*", "/*", "*/"]
            let shown = LegalText.paragraphs(text).joined(separator: "\n").split(whereSeparator: \.isWhitespace)
            XCTAssertEqual(shown.filter { !marks.contains($0) }, text.split(whereSeparator: \.isWhitespace).filter { !marks.contains($0) }, name)
        }
    }
}
