// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

enum AppInfo {
    static var version: String { value("CFBundleShortVersionString") }
    static var build: String { value("CFBundleVersion") }
    static let project = URL(string: "https://github.com/phil1998n/Raidboard/tree/ios")!
    static let issues = URL(string: "https://github.com/phil1998n/Raidboard/issues")!

    private static func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "–" }
}

/// Version, origin and the three legal pages, in the order of the Android app.
struct AboutCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Raidboard").font(.raidTitle)
                Text("Version \(AppInfo.version) (\(AppInfo.build))").font(.raidSmall).foregroundStyle(Color.raidMuted)
                    .accessibilityIdentifier("liveVersion")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Free software under the GNU GPL 3.0.")
                Text("Raidboard is an independent project. It is not made or endorsed by Lime Technology, Inc. Unraid® is a registered trademark of Lime Technology, Inc.")
            }
            .font(.raidSmall).foregroundStyle(Color.raidMuted)
            NavigationLink { CreditsScreen() } label: {
                IconRow(Text("Credits"), Text("Who is behind Raidboard")) { IconDisc(symbol: "heart") }
            }.accessibilityIdentifier("liveCredits")
            NavigationLink { PrivacyScreen() } label: {
                IconRow(Text("Privacy"), Text("No tracking, no account")) { IconDisc(symbol: "checkmark.shield") }
            }.accessibilityIdentifier("livePrivacy")
            NavigationLink { LicensesScreen() } label: {
                IconRow(Text("Licenses"), Text("Font, icons and libraries")) { IconDisc(symbol: "info.circle") }
            }.accessibilityIdentifier("liveLicenses")
        }.raidCard()
    }
}

/// A page of cards below the settings.
struct AboutPage<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gutter.gap, content: content)
                .buttonStyle(.plain)
                .padding(.horizontal, Gutter.page).padding(.vertical, 12)
        }
        .background(Color.raidBackground).foregroundStyle(Color.raidText)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

/// Carries the legal notices of section 5d and 7b of the GPL. They have to
/// stay in every version made from this one.
struct CreditsScreen: View {
    var body: some View {
        AboutPage(title: "Credits") {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Idea and development").font(.raidBody).foregroundStyle(Color.raidMuted)
                    Text(verbatim: "Philipp Niebler").font(.raidHeadline)
                }
                Link(destination: AppInfo.project) { PillLabel(title: "Raidboard on GitHub", symbol: "arrow.up.right") }
                    .accessibilityIdentifier("projectPage")
                Text("Source code, bug reports and ideas").font(.raidSmall).foregroundStyle(Color.raidMuted)
            }.raidCard()
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "Raidboard · © 2026 Philipp Niebler").font(.raidTitle).foregroundStyle(Color.raidText)
                    Text("Native version of Raidboard for iPhone.")
                    Text("Raidboard is free software under the GNU GPL 3.0 with additional terms. You may use it, change it and pass it on. These credits must be kept, and modified versions need their own name and icon.")
                    Text("There is no warranty, as far as the law allows.")
                }
                .font(.raidBody).foregroundStyle(Color.raidMuted)
                NavigationLink { LicensesScreen() } label: {
                    IconRow(Text("Licenses"), Text("Font, icons and libraries")) { IconDisc(symbol: "info.circle") }
                }.accessibilityIdentifier("openLicenses")
            }.raidCard()
            SectionTitle("Made possible by").padding(.top, 8)
            Text("Instrument Sans, Simple Icons, libssh2 and OpenSSL. Thank you to everyone who works on them.")
                .font(.raidBody).foregroundStyle(Color.raidMuted).raidCard()
        }
    }
}

struct LicensesScreen: View {
    private struct Entry: Identifiable {
        let file: String
        var type: String? = "txt"
        let name: Text
        let title: LocalizedStringKey
        let text: LocalizedStringKey
        let symbol: String
        let id: String
    }

    private static let app = [
        Entry(file: "LICENSE", type: nil, name: Text(verbatim: "Raidboard"), title: "GPL-3.0-only", text: "GNU General Public License 3.0", symbol: "server.rack", id: "licenseGPL"),
        Entry(file: "ADDITIONAL-TERMS", type: "md", name: Text("Additional terms"), title: "Additional terms", text: "Credits, name and icon", symbol: "doc.text", id: "licenseTerms")
    ]
    private static let parts = [
        Entry(file: "InstrumentSans", name: Text(verbatim: "Instrument Sans"), title: "Instrument Sans", text: "Font, SIL Open Font License 1.1", symbol: "textformat", id: "licenseFont"),
        Entry(file: "ProgramLogos", name: Text(verbatim: "Simple Icons"), title: "Simple Icons", text: "Logos of the containers, CC0 1.0 and others", symbol: "shippingbox", id: "licenseIcons"),
        Entry(file: "libssh2-LICENSE", name: Text(verbatim: "libssh2"), title: "libssh2", text: "Terminal and files over SSH, BSD license", symbol: "terminal", id: "licenseSSH"),
        Entry(file: "OpenSSL-LICENSE", name: Text(verbatim: "OpenSSL"), title: "OpenSSL", text: "Encryption for SSH, Apache License 2.0", symbol: "lock", id: "licenseOpenSSL")
    ]

    var body: some View {
        AboutPage(title: "Licenses") {
            card(Self.app)
            SectionTitle("Font, icons and libraries").padding(.top, 8)
            card(Self.parts)
            Text("Program logos from Simple Icons are trademarks of their respective owners.")
                .font(.raidSmall).foregroundStyle(Color.raidMuted)
        }
    }

    private func card(_ entries: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(entries) { entry in
                NavigationLink { LegalDocument(resource: entry.file, type: entry.type, title: entry.title) } label: {
                    IconRow(entry.name, Text(entry.text)) { IconDisc(symbol: entry.symbol) }
                }.accessibilityIdentifier(entry.id)
            }
        }.raidCard()
    }
}

/// The files keep their original form. On screen only the line breaks of a
/// fixed width and the marks of a source comment go, never a word.
enum LegalText {
    static func paragraphs(_ text: String) -> [String] {
        let lines = text.replacing("\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.trimmingCharacters(in: .whitespaces).replacing(/^(\/\*|\*\/|\*(?=\s|$))\s*/, with: "")
        }
        return lines.split(whereSeparator: \.isEmpty).map { block in
            var result = "", last = ""
            for line in block {
                let wrapped = last.count > 45 && !line.hasPrefix("Copyright") && !line.hasPrefix("#") && !line.hasPrefix("- ")
                if !result.isEmpty { result += wrapped ? " " : "\n" }
                result += line
                last = line
            }
            return result
        }
    }
}

private struct LegalDocument: View {
    let resource: String
    let type: String?
    let title: LocalizedStringKey

    var body: some View {
        ScrollView {
            if let url = Bundle.main.url(forResource: resource, withExtension: type),
               let content = try? String(contentsOf: url, encoding: .utf8) {
                let paragraphs = LegalText.paragraphs(content)
                LazyVStack(alignment: .leading, spacing: 16) {
                    if let first = paragraphs.first {
                        Text(verbatim: first).font(first.count < 120 ? .raidTitle : .raid(15)).accessibilityIdentifier("legalStart")
                    }
                    ForEach(paragraphs.indices.dropFirst(), id: \.self) { index in
                        Text(verbatim: paragraphs[index]).font(.raid(15))
                    }
                }
                .textSelection(.enabled).padding(20)
            } else {
                Text("This section could not be loaded.")
            }
        }
        .background(Color.raidBackground).foregroundStyle(Color.raidText)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
