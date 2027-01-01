// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// What the app stores and who receives something. Every sentence describes
/// this version of the code. Whoever changes storage or adds a receiver has
/// to change it here as well.
struct PrivacyScreen: View {
    /// The demo never connects, so it starts with that and has no links.
    var demo = false

    var body: some View {
        AboutPage(title: "Privacy") {
            if demo {
                SectionTitle("Offline simulation")
                card {
                    Text("The demo uses bundled examples. It does not contact a server or ask for credentials.")
                        .accessibilityIdentifier("privacyOffline")
                    Text("Sample files and simulated actions disappear when you close their screens.")
                    Text("This simulation uses no device passcode or biometrics.")
                }
            }
            card {
                IconDisc(symbol: "checkmark.shield", fill: .raidOrange, tint: .ink)
                Text("Raidboard only connects to the servers you add. There is no account, no advertising and no tracking. The developer receives no data.")
                    .font(.raidTitle).accessibilityIdentifier("privacySummary")
            }

            SectionTitle("On this iPhone").padding(.top, 8)
            card {
                item("Servers and keys", "Names, addresses, certificates and API keys of your servers are kept in the Keychain of this iPhone. They are not synchronized with iCloud.")
                item("Last readings", "For a quick start, the Keychain also keeps a few numbers of each server, such as free space, load and how many containers are running.")
                item("Passwords", "A password you type stays in memory for this one connection and is never saved. Raidboard never receives your face, fingerprint or passcode.")
                item("Terminal, files and waking", "Raidboard remembers the confirmed SSH host key and port of a server and its hardware addresses for waking. Terminal text is not saved. A file or log you open or share is kept in protected storage until you close its page. If you turn on signing in without a password, a secret key is created in the security chip of this iPhone and never leaves it.")
                item("Settings", "Appearance, language, visible sections and pinned containers are saved in the app.")
            }

            SectionTitle("Who receives something").padding(.top, 8)
            card {
                item("Your server", "It receives every request together with the API key, and your password when you sign in. Over unencrypted HTTP, others on the same network can read this.")
                item("Your home network", "When you add a server, Raidboard searches the local network for it. When you wake a server, its hardware address goes to all devices there. Nothing else is in these signals.")
                item("Other websites", "Pages of Unraid and your containers can load content from other servers, for example icons of apps. Those servers see your IP address, but neither your key nor your password.")
                item("Other apps", "An app receives a file only when you share it with that app.")
                if ServerToolbox.checks != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Notifications").font(.raidTitle).accessibilityAddTraits(.isHeader)
                        Text(String(localized: "warning.privacy", table: "ReleaseTech", bundle: LanguageStore.shared.bundle))
                            .font(.raid(15)).foregroundStyle(Color.raidMuted)
                    }
                }
            }

            SectionTitle("Delete your data").padding(.top, 8)
            card {
                item("On this iPhone", "Removing a server in Raidboard deletes its addresses, keys and readings. Do this before you delete the app, because iOS can keep entries in the Keychain.")
                item("On your server", "The API key stays valid until you delete it in Unraid under Settings, Management Access, API Keys. Files you delete are in the folder .Raidboard-Trash of their share until you remove them for good. Turn off signing in without a password before you remove a server, otherwise an unused entry stays in the SSH keys of root.")
            }

            if !demo {
                card {
                    item("Questions", "Ask on GitHub. Everything there is public, so please do not post keys or addresses.")
                    Link(destination: AppInfo.issues) { SoftLabel(title: "Open GitHub", symbol: "arrow.up.right") }
                }
            }
            Text("As of January 1, 2027").font(.raidSmall).foregroundStyle(Color.raidMuted)
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 18, content: content).font(.raidBody).raidCard()
    }

    private func item(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.raidTitle).accessibilityAddTraits(.isHeader)
            Text(text).font(.raid(15)).foregroundStyle(Color.raidMuted)
        }
    }
}
