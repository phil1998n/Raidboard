// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct CreditsScreen: View {
    var body: some View {
        List {
            Section {
                Text("Native iOS adaptation of Raidboard for Android. This build uses sample data only.")
                Text(verbatim: "Raidboard · © 2026 Philipp Niebler")
                Text(verbatim: "https://github.com/phil1998n/Raidboard")
                    .font(.footnote).textSelection(.enabled)
            }
            Section {
                NavigationLink {
                    LegalDocument(resource: "LICENSE", type: nil, title: "GPL-3.0-only")
                } label: { Text(verbatim: "GPL-3.0-only") }
                .accessibilityIdentifier("licenseGPL")
                NavigationLink {
                    LegalDocument(resource: "ADDITIONAL-TERMS", type: "md", title: "Additional terms")
                } label: { Text("Additional terms") }
                .accessibilityIdentifier("licenseTerms")
            } header: {
                Text("Licenses")
            } footer: {
                Text(verbatim: "GPL-3.0-only · ADDITIONAL-TERMS.md")
                Text("Program logos from Simple Icons are trademarks of their respective owners.")
            }
        }
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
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
                let paragraphs = content.components(separatedBy: "\n\n")
                LazyVStack(alignment: .leading, spacing: 16) {
                    if let first = paragraphs.first {
                        Text(verbatim: first).font(.headline).accessibilityIdentifier("legalStart")
                    }
                    ForEach(paragraphs.indices.dropFirst(), id: \.self) { index in
                        Text(verbatim: paragraphs[index])
                    }
                }
                .textSelection(.enabled).padding(20)
            } else {
                Text("This section could not be loaded.")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DemoPrivacyScreen: View {
    var body: some View {
        List {
            Section("Offline simulation") {
                Text("The demo uses bundled examples. It does not contact a server or ask for credentials.")
                    .accessibilityIdentifier("privacyOffline")
                Text("Sample files and simulated actions disappear when you close their screens.")
            }
            Section("On this iPhone") {
                Text("Appearance, visible tabs, dashboard layout and pinned containers are saved on this device.")
                Text("This simulation uses no device passcode or biometrics.")
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
