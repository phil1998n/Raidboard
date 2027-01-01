// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import SwiftUI

/// The demo can open its own snapshot. A server link contributes only a route
/// to the current session, even when the IDs match the demo exactly.
struct ReadLink<Destination: View, Label: View>: View {
    let origin: DashboardOrigin
    let page: ServerPage
    @ViewBuilder let demo: () -> Destination
    @ViewBuilder let label: () -> Label

    var body: some View {
        switch origin {
        case .demo: NavigationLink(destination: demo, label: label)
        case .server: NavigationLink(value: page, label: label)
        }
    }
}

struct ServerDestination: View {
    let page: ServerPage
    let navigation: ServerNavigation
    @Binding var tabs: TabVisibility
    @Binding var archive: Bool
    let openUsage: ((Overview.Service) -> Void)?
    let openLogs: ((Overview.Service) -> Void)?

    var body: some View {
        if let value = navigation.value, page.available(in: value) {
            switch page {
            case .network:
                NetworkDetail(origin: .server)
            case .power:
                if let power = value.power { PowerDetail(origin: .server, power: power) }
            case .drive(let id):
                if let disk = value.drive(id) { DiskDetail(origin: .server, disk: disk) }
            case .shares:
                List { ShareList(origin: .server, shares: value.shares) }.navigationTitle("Shares")
            case .share(let id):
                if let share = value.shares.items?.first(where: { $0.id == id }) {
                    ShareDetail(origin: .server, share: share)
                }
            case .alerts:
                List { AlertList(origin: .server, value: value, selection: $archive) }
                    .navigationTitle("Alerts").navigationBarTitleDisplayMode(.inline)
            case .notice(let id, let archived):
                if let notice = value.notice(id, archived: archived) {
                    NoticeDetail(origin: .server, item: notice)
                }
            case .container(let id):
                if let item = value.containers.first(where: { $0.id == id }) {
                    service(item, docker: true)
                }
            case .machine(let id):
                if let item = value.machines.first(where: { $0.id == id }) {
                    service(item, docker: false)
                }
            case .tabs:
                ServerTabEditor(tabs: $tabs)
            }
        }
    }

    private func service(_ item: Overview.Service, docker: Bool) -> some View {
        List {
            Section("Status") {
                if docker {
                    ServiceLabel(service: item)
                    if let image = item.image { Text(verbatim: image).font(.callout.monospaced()) }
                    ForEach(item.ports, id: \.self) { port in
                        LabeledContent("Port", value: port)
                    }
                } else {
                    LabeledContent("Status") { Text(item.state.vmTitle).foregroundStyle(item.state.vmColor) }
                }
            }
            if docker, let openLogs {
                Section {
                    Button { openLogs(item) } label: { Label("Logs", systemImage: "text.alignleft") }
                        .accessibilityIdentifier("serverLogs")
                } footer: {
                    Text("View up to 300 lines. Logs refresh every five seconds while open and may contain private data.")
                }
            }
            if docker, let openUsage {
                Section {
                    Button("Check storage use") { openUsage(item) }
                        .accessibilityIdentifier("serverMeasure")
                } footer: {
                    Text("The server measures all containers. Only this container’s values will be shown.")
                }
            }
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ServerTabEditor: View {
    @Binding var tabs: TabVisibility
    @Environment(\.dismiss) private var dismiss
    var body: some View { TabEditor(tabs: $tabs, close: { dismiss() }) }
}
