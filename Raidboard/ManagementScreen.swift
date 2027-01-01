// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

enum ManagementDestination {
    case storage, containers, machines, plugin, practice, settings
}

struct ManagementRow: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let icon: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3).frame(width: 44, height: 44)
                .background(Color.raidBackground, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

struct ManagementScreen: View {
    let profile: DemoProfile
    let value: Overview
    let open: (ManagementDestination) -> Void
    @Environment(OverviewStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Everything on \(value.name)").foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Image(systemName: "eye").font(.title3).frame(width: 44, height: 44)
                        .background(Color.raidBackground, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Demo · Read only").font(.headline)
                        if profile == .tower {
                            Text("Only the offline examples can be changed.").font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            Text("This profile lacks the required read permissions.").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(18).background(Color.raidCard, in: .rect(cornerRadius: 28))
                if profile == .tower, value.name == profile.name {
                    group("Server") {
                        if value.shares.items != nil {
                            NavigationLink {
                                List { ShareList(origin: .demo(profile), shares: value.shares) }.navigationTitle("Shares")
                            } label: {
                                ManagementRow(title: "Shares", subtitle: "Space used and available", icon: "folder")
                            }
                            .accessibilityIdentifier("manageShares")
                        }
                        if store.sampleScope != nil { SampleFilesButton(inManagement: true) }
                        link(.storage, "manageStorage", "Array and drives", "Pools, parity and SMART", "internaldrive")
                    }
                    group("Apps and extensions") {
                        if value.dockerAvailable {
                            link(.containers, "manageContainers", "Containers", "Status, storage and logs", "shippingbox")
                        }
                        if value.vmsAvailable {
                            link(.machines, "manageVMs", "Virtual machines", "View VM status", "desktopcomputer")
                        }
                        link(.plugin, "managePlugin", "Raidboard Plugin", "Hardware and history", "chart.xyaxis.line")
                    }
                    group("System") {
                        if store.canPractice {
                            link(.practice, "managePractice", "Practice actions", "Offline simulation", "play.rectangle")
                        }
                        link(.settings, "manageSettings", "Settings", "Appearance and overview", "gearshape")
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.bottom, 20)
        }
        .background(Color.raidBackground)
        .navigationTitle("Manage")
    }

    private func group(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: content)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Color.raidCard, in: .rect(cornerRadius: 28))
        }
    }

    private func link(_ route: ManagementDestination, _ id: String, _ title: LocalizedStringKey,
                      _ subtitle: LocalizedStringKey, _ symbol: String) -> some View {
        Button { open(route) } label: {
            ManagementRow(title: title, subtitle: subtitle, icon: symbol)
        }
        .accessibilityIdentifier(id)
    }
}
