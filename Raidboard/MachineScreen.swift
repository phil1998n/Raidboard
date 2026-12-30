// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct RunningCount: View {
    let services: [Overview.Service]

    var body: some View {
        Text("\(services.filter(\.running).count) of \(services.count) running")
            .foregroundStyle(.secondary)
    }
}

struct MachineScreen: View {
    let value: Overview

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !value.canReadVMs {
                    Text("This profile lacks the required read permissions.")
                } else if !value.vmsAvailable {
                    Text("Services could not be loaded.")
                } else {
                    RunningCount(services: value.machines)
                    if value.machines.isEmpty { Text("No entries") }
                    ForEach(value.machines) { machine in
                        NavigationLink {
                            List {
                                Section("Demo · Read only") {
                                    LabeledContent("Name", value: machine.name)
                                    LabeledContent("Status") { state(machine) }
                                        .accessibilityElement(children: .ignore)
                                        .accessibilityLabel("Status")
                                        .accessibilityValue(Text(status(machine)))
                                        .accessibilityIdentifier("vmStatus")
                                    LabeledContent("Identifier", value: machine.id)
                                }
                            }.navigationTitle(machine.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 16) {
                                Image(systemName: "desktopcomputer")
                                    .font(.title2).frame(width: 56, height: 56)
                                    .foregroundStyle(machine.running ? Color.ink : Color.secondary)
                                    .background(machine.running ? Color.raidOrange : Color.raidBackground, in: Circle())
                                HStack {
                                    Text(verbatim: machine.name).font(.title2.bold())
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                                state(machine).font(.subheadline.weight(.medium))
                            }
                            .multilineTextAlignment(.leading)
                            .padding(20)
                            .background(Color.raidCard, in: .rect(cornerRadius: 32))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("vm-" + machine.id)
                    }
                    Label("Demo · Read only", systemImage: "lock")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.bottom, 20)
        }
        .background(Color.raidBackground)
        .navigationTitle("VMs")
    }

    private func state(_ machine: Overview.Service) -> some View {
        Text(status(machine))
            .foregroundStyle(machine.state == .crashed ? Color.red : (machine.running ? .primary : .secondary))
    }

    private func status(_ machine: Overview.Service) -> LocalizedStringKey {
        switch machine.state {
        case .running: "Running"
        case .paused: "Paused"
        case .stopped: "Off"
        case .crashed: "Crashed"
        case .unknown: "Unknown"
        }
    }
}
