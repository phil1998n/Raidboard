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

extension VMAction {
    var title: LocalizedStringKey {
        switch self {
        case .start: "Start"
        case .stop: "Shut down"
        case .restart: "Restart"
        case .pause: "Pause"
        case .resume: "Resume"
        case .forceStop: "Force stop"
        }
    }

    var icon: String {
        switch self {
        case .start, .resume: "play.fill"
        case .stop: "power"
        case .restart: "arrow.clockwise"
        case .pause: "pause.fill"
        case .forceStop: "bolt.fill"
        }
    }
}

extension Overview.Service.State {
    var vmTitle: LocalizedStringKey {
        switch self {
        case .running: "Running"
        case .paused: "Paused"
        case .stopped: "Off"
        case .crashed: "Crashed"
        case .unknown: "Unknown"
        }
    }

    var vmColor: Color {
        Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            switch self {
            case .running: return dark ? .systemGreen : UIColor(red: 0.02, green: 0.45, blue: 0.21, alpha: 1)
            case .paused: return dark ? .systemOrange : UIColor(red: 0.65, green: 0.28, blue: 0, alpha: 1)
            case .crashed: return dark ? .systemRed : UIColor(red: 0.74, green: 0.12, blue: 0.14, alpha: 1)
            default: return dark ? .secondaryLabel : UIColor(white: 0.39, alpha: 1)
            }
        })
    }
}

struct MachineScreen: View {
    @Environment(\.scenePhase) private var lifecycle
    let value: Overview
    let store: OverviewStore

    var body: some View {
        let scope = store.machineScope
        let machines = scope?.machines ?? value.machines
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !value.canReadVMs {
                    Text("This profile lacks the required read permissions.")
                } else if !value.vmsAvailable {
                    Text("Services could not be loaded.")
                } else {
                    RunningCount(services: machines)
                    if machines.isEmpty { Text("No entries") }
                    ForEach(machines) { machine in
                        card(machine, scope: scope)
                    }
                    if let scope {
                        Label("Offline simulation", systemImage: "play.rectangle")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let last = store.machineDemo.last {
                            HStack {
                                Text(verbatim: last.target.name)
                                if last.command == .restart { Text("Restart simulated") }
                                else { Text(last.command.result.vmTitle) }
                            }
                            .font(.subheadline.weight(.semibold))
                            Button("Reset simulation") {
                                guard lifecycle == .active else { return }
                                store.resetMachines(from: scope)
                            }.accessibilityIdentifier("vmReset")
                        }
                    } else {
                        Label("Demo · Read only", systemImage: "lock")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.bottom, 20)
        }
        .background(Color.raidBackground)
        .navigationTitle("VMs")
        .navigationDestination(for: String.self) { id in
            MachineDetail(store: store, id: id)
        }
    }

    private func card(_ vm: Overview.Service, scope: MachineDemo.Scope?) -> some View {
        let more = MachineDemo.Command.more(vm.state)
        let active = vm.running || vm.state == .paused
        let home = vm.name.lowercased() == "home assistant"
        let brand = home ? Color(red: 18 / 255, green: 152 / 255, blue: 195 / 255) : Color.blue
        return HStack(spacing: 12) {
            NavigationLink(value: vm.id) {
                VStack(alignment: .leading, spacing: 22) {
                    ZStack {
                        Circle().fill(active ? brand : Color.raidBackground)
                        if home {
                            Image("Container_homeassistant").resizable().scaledToFit().frame(width: 32)
                        } else {
                            Text(verbatim: vm.name.prefix(1).uppercased()).font(.title2.bold())
                        }
                    }
                    .foregroundStyle(active ? Color.white : .secondary)
                    .frame(width: 60, height: 60).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: vm.name).font(.title2.bold())
                        Text(vm.state.vmTitle).font(.subheadline.weight(.semibold))
                            .foregroundStyle(vm.state.vmColor)
                    }.frame(minHeight: 60, alignment: .leading)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("vm-" + vm.id)

            if let scope, let primary = MachineDemo.Command.primary(vm.state) {
                VStack(spacing: 16) {
                    if !more.isEmpty {
                        Menu {
                            ForEach(more, id: \.self) { command in
                                Button(role: command == .forceStop ? .destructive : nil) {
                                    guard lifecycle == .active else { return }
                                    store.beginMachine(command, on: vm, from: scope)
                                } label: { Label(command.title, systemImage: command.icon) }
                            }
                        } label: {
                            Image(systemName: "ellipsis").font(.title3.bold())
                                .frame(width: 48, height: 48).background(Color.raidBackground, in: Circle())
                        }
                        .tint(.primary)
                        .accessibilityLabel("More actions")
                        .accessibilityValue(Text(verbatim: vm.name))
                        .accessibilityIdentifier("vmMenu-" + vm.id)
                    }
                    Spacer(minLength: 0)
                    Button {
                        guard lifecycle == .active else { return }
                        store.beginMachine(primary, on: vm, from: scope)
                    } label: {
                        Image(systemName: primary.icon).font(.title2.bold())
                            .frame(width: 60, height: 60)
                            .foregroundStyle(primary == .stop ? Color.ink : Color.raidCard)
                            .background(primary == .stop ? Color.raidOrange : Color.primary, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(primary.title))
                    .accessibilityValue(Text(verbatim: vm.name))
                    .accessibilityIdentifier("vmPower-" + vm.id)
                }
            }
        }
        .padding(20)
        .background(Color.raidCard, in: .rect(cornerRadius: 32))
    }
}

private struct MachineDetail: View {
    let store: OverviewStore
    let id: String

    var body: some View {
        if store.canAccess, case .ready(let value) = store.phase,
           let vm = (store.machineScope?.machines ?? value.machines).first(where: { $0.id == id }) {
            List {
                Section {
                    LabeledContent("Name", value: vm.name)
                    LabeledContent("Status") { Text(vm.state.vmTitle).foregroundStyle(vm.state.vmColor) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Status")
                        .accessibilityValue(Text(vm.state.vmTitle))
                        .accessibilityIdentifier("vmStatus")
                    LabeledContent("Identifier", value: vm.id)
                } header: {
                    if store.machineScope != nil { Text("Offline simulation") }
                    else { Text("Demo · Read only") }
                }
            }.navigationTitle(vm.name)
        }
    }
}

struct MachineConfirmation: View {
    @Environment(\.scenePhase) private var lifecycle
    let store: OverviewStore
    let request: MachineDemo.Request

    var body: some View {
        let current = request == store.machineDemo.pending && request.scope == store.machineScope
        NavigationStack {
            List {
                Section {
                    LabeledContent("Profile") { Text(verbatim: DemoProfile.tower.name) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Profile")
                        .accessibilityValue(Text(verbatim: DemoProfile.tower.name))
                        .accessibilityIdentifier("vmProfile")
                    LabeledContent("Name", value: request.target.name)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Name")
                        .accessibilityValue(Text(verbatim: request.target.name))
                        .accessibilityIdentifier("vmTarget")
                    LabeledContent("Identifier", value: request.target.id)
                    LabeledContent("Status") { Text(request.target.state.vmTitle) }
                } footer: {
                    Text("This exercise uses sample data. No network connection is made.")
                }
                Button(role: request.command == .forceStop ? .destructive : nil) {
                    guard lifecycle == .active, current else { return }
                    store.confirmMachine(request)
                } label: {
                    Label("Confirm simulation", systemImage: request.command.icon)
                }
                .accessibilityIdentifier("vmConfirm")
            }
            .navigationTitle(request.command.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { store.cancelMachine(request) }.accessibilityIdentifier("vmCancel")
                }
            }
        }
        .presentationDetents([.fraction(0.65), .large])
        .coveredWhenInactive(also: !current)
    }
}
