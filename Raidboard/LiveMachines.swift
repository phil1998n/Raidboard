// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct LiveMachines: View {
    let home: ServerHome
    let run: ServerUpdates?
    let value: Overview

    var body: some View {
        let known = value.canReadVMs && value.vmsAvailable
        LivePage(title: Text("VMs"), subtitle: known
            ? Text("\(value.machines.filter(\.running).count) of \(value.machines.count) running") : nil) {
            if !value.canReadVMs {
                MessageCard(symbol: "lock", text: Text("This profile lacks the required read permissions."))
                    .accessibilityIdentifier("serverDenied")
            } else if !value.vmsAvailable {
                MessageCard(symbol: "desktopcomputer", title: "No VM service",
                            text: Text("Unraid reports no virtual machines. Turn on the VM service in the Unraid settings if you need it."))
            } else if value.machines.isEmpty {
                MessageCard(symbol: "desktopcomputer", text: Text("No entries"))
            }
            if known {
                ForEach(value.machines.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { vm in
                    MachineCard(home: home, run: run, value: value, vm: vm, link: true)
                }
                AccessHint(home: home, value: value, area: .vms)
            }
        }
    }
}

struct MachineCard: View {
    let home: ServerHome
    let run: ServerUpdates?
    let value: Overview
    let vm: Overview.Service
    let link: Bool
    @AppStorage("server.viewOnly") private var viewOnly = false

    var body: some View {
        let options = VMAction.more(vm.state)
        let allowed = !viewOnly && value.controlAreas.contains(.vms)
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                ContainerIcon(item: vm, circle: true, machine: true)
                Spacer()
                if allowed, !options.isEmpty {
                    Menu {
                        ForEach(options, id: \.self) { ActionButton(run: run, action: .vm($0, vm)) }
                    } label: { RoundLabel(symbol: "ellipsis", fill: .raidSoft, size: 48) }
                    .accessibilityLabel("More actions")
                    .disabled(home.access.stale || run?.executing != false)
                    .accessibilityIdentifier("vmOptions-" + vm.id)
                }
            }
            HStack(spacing: 12) {
                if link {
                    NavigationLink(value: ServerPage.machine(vm.id)) { name }
                        .buttonStyle(.plain).accessibilityIdentifier("serverVM-" + vm.id)
                } else { name }
                if allowed, let command = VMAction.primary(vm.state) {
                    let stop = command == .stop
                    ActionControl(run: run, action: .vm(command, vm)) {
                        RoundLabel(symbol: stop ? "power" : "play.fill", fill: stop ? .raidOrange : .raidText,
                                   tint: stop ? .ink : .raidOnAction, size: 60)
                    }
                }
            }
        }
        .raidCard(radius: 32)
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: vm.name).font(.raid(22, .semibold, relativeTo: .title2)).tracking(-0.3)
            Text(vm.state.vmTitle).font(.raidLabel).foregroundStyle(vm.state.containerColor)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}
