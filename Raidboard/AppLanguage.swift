// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation
import SwiftUI
import Synchronization

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system, german = "de", english = "en", spanish = "es"
    var id: Self { self }

    /// Every language is named in itself, so it can be found again.
    var name: Text {
        switch self {
        case .system: Text("Same as iPhone")
        case .german: Text(verbatim: "Deutsch")
        case .english: Text(verbatim: "English")
        case .spanish: Text(verbatim: "Español")
        }
    }
}

/// The choice is stored where iOS keeps the language of an app. The iPhone
/// settings therefore show the same one, and system dialogs follow with the
/// next start. Texts of the app change at once: reading `bundle` or `locale`
/// in a view body is enough to have it drawn again.
final class LanguageStore: Observable, Sendable {
    static let shared: LanguageStore = {
        #if DEBUG && targetEnvironment(simulator)
        // Every offline test has its own choice, like its own profiles.
        if SimulatorServer.enabled, let name = ProcessInfo.processInfo.environment["RBTestProfiles"] { return LanguageStore(suite: name) }
        #endif
        return LanguageStore()
    }()
    private static let key = "AppleLanguages"

    private struct Value: Sendable {
        let choice: AppLanguage
        let bundle: Bundle
        let locale: Locale
    }

    private let registrar = ObservationRegistrar()
    private let value: Mutex<Value>
    private let suite: String?

    /// Tests pass their own suite and never touch the language of the app.
    init(suite: String? = nil) {
        self.suite = suite
        value = Mutex(Self.read(suite))
    }

    var choice: AppLanguage { current.choice }
    var bundle: Bundle { current.bundle }
    var locale: Locale { current.locale }

    private var current: Value {
        registrar.access(self, keyPath: \.choice)
        return value.withLock { $0 }
    }

    func choose(_ language: AppLanguage) {
        let defaults = Self.defaults(suite)
        registrar.withMutation(of: self, keyPath: \.choice) {
            if language == .system { defaults.removeObject(forKey: Self.key) } else { defaults.set([language.rawValue], forKey: Self.key) }
            let next = Self.read(suite)
            value.withLock { $0 = next }
        }
    }

    private static func defaults(_ suite: String?) -> UserDefaults { suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    private static func read(_ suite: String?) -> Value {
        let defaults = defaults(suite), main = Bundle.main
        // Only what belongs to this app. The general list also holds the languages of the iPhone.
        let own = (suite ?? main.bundleIdentifier).flatMap { defaults.persistentDomain(forName: $0)?[key] as? [String] }
        let choice = own?.first.flatMap { Locale.Language(identifier: $0).languageCode?.identifier }.flatMap(AppLanguage.init(rawValue:)) ?? .system
        let code = choice != .system ? choice.rawValue
            : Bundle.preferredLocalizations(from: main.localizations, forPreferences: defaults.stringArray(forKey: key)).first ?? "en"
        let bundle = code == main.preferredLocalizations.first ? main
            : main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? main
        return Value(choice: choice, bundle: bundle, locale: locale(code))
    }

    /// Region, clock and number format stay those of the iPhone.
    private static func locale(_ code: String) -> Locale {
        let phone = Locale.current
        guard phone.language.languageCode?.identifier != code else { return phone }
        var parts = Locale.Components(locale: phone)
        parts.languageComponents = Locale.Language.Components(languageCode: Locale.LanguageCode(code), region: phone.region)
        return Locale(components: parts)
    }
}

extension Locale {
    static var app: Locale { LanguageStore.shared.locale }
}

// These take the place of the versions from Foundation in the whole app.
// Those only know the language the app was started with.
extension String {
    init(localized key: String.LocalizationValue) {
        let language = LanguageStore.shared
        self.init(localized: key, bundle: language.bundle, locale: language.locale)
    }
}

extension Date {
    func formatted(date: FormatStyle.DateStyle, time: FormatStyle.TimeStyle) -> String {
        formatted(FormatStyle(date: date, time: time, locale: .app))
    }
}

struct LanguageScreen: View {
    private let store = LanguageStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Raidboard speaks German, English and Spanish.").font(.raidBody).foregroundStyle(Color.raidMuted)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(AppLanguage.allCases) { language in
                        let active = language == store.choice
                        Button { store.choose(language) } label: {
                            IconRow(title: language.name, text: nil) {
                                IconDisc(symbol: language == .system ? "iphone" : "globe", fill: active ? .raidOrange : .raidSoft,
                                         tint: active ? .ink : .raidText)
                            } trailing: {
                                if active { Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)) }
                            }
                        }
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("language-" + language.rawValue)
                    }
                }.raidCard()
                Text("Dialogs of iOS change with the next start of Raidboard.").font(.raidSmall).foregroundStyle(Color.raidMuted)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Gutter.page).padding(.vertical, 12)
        }
        .background(Color.raidBackground).foregroundStyle(Color.raidText)
        // A plain text, because the bar keeps a title whose key stays the same.
        .navigationTitle(String(localized: "Language")).navigationBarTitleDisplayMode(.inline)
    }
}
