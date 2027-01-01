// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// A single or manually refreshed session without controls. A connected
/// server uses LiveDashboard.
struct ServerDashboard: View {
    let value: Overview
    let endpoint: ServerEndpoint
    let label: String?
    let stored: Bool
    let showAddress: Bool
    let openHistory: (() -> Void)?
    let openUsage: ((Overview.Service) -> Void)?
    let openLogs: ((Overview.Service) -> Void)?
    let readAt: Date?
    let navigation: ServerNavigation
    let stale: Bool
    let updating: Bool
    let updatesID: UUID?
    let checkingArea: Bool
    let showArea: (DashboardArea, UUID) -> Void
    let beginUpdates: ((DashboardArea) -> Void)?
    let stopUpdates: (UUID) -> Void
    let refresh: (() -> Void)?
    let change: () -> Void
    let close: () -> Void
    let simulateChange: (() -> Void)?

    @AppStorage("server.viewOnly") private var viewOnly = false
    @State private var area: DashboardArea = .overview
    @State private var storage = Storage.Selection()
    @State private var tabs = TabVisibility()
    @State private var confirmingUpdates = false

    var body: some View {
        VStack(spacing: 0) {
            sessionBar
            if stale || updatesID != nil { updateStatus }
            if endpoint.url.scheme == "http" {
                Label("Unencrypted HTTP", systemImage: "lock.open.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.tint)
            }
            if showAddress {
                Text(verbatim: String(endpoint.url.absoluteString.dropLast("/graphql".count)))
                    .font(.footnote.monospaced()).foregroundStyle(.primary)
                    .padding(.horizontal, 18).padding(.bottom, 6)
                    .accessibilityIdentifier("activeAddress")
            }
            DashboardTabs(area: $area, tabs: tabs) { target in
                let waiting = checkingArea && area == target
                CheckedTab(waiting: waiting, area: target, navigation: navigation, tabs: $tabs,
                           openUsage: target == .containers && area == target ? openUsage : nil,
                           openLogs: target == .containers && area == target ? openLogs : nil) {
                    switch target {
                    case .overview: overview
                    case .storage:
                        Storage(origin: .server, value: value, selection: storage, stale: stale,
                                openHistory: area == .storage ? openHistory : nil)
                            .id(ObjectIdentifier(storage))
                    case .containers:
                        ServerServices(value: value, docker: true)
                    case .machines:
                        ServerServices(value: value, docker: false)
                    case .manage: management
                    }
                }
            }
            .onChange(of: area) { _, selected in
                if let updatesID { showArea(selected, updatesID) }
            }
        }
        .onChange(of: value.disks.map(\.id)) { _, ids in
            if let choice = storage.choice, !ids.contains(choice) { storage.choice = nil }
        }
        .environment(\.serverInterfaces, value.interfaces)
        .environment(\.trafficMode, updatesID != nil ? .active : (beginUpdates == nil ? .single : .stopped))
        .background(Color.raidBackground)
        .privacySensitive()
        .alert("Refresh automatically?", isPresented: $confirmingUpdates) {
            Button("Start automatic refresh") { beginUpdates?(area) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Refresh the selected tab every 5–60 seconds using the saved key. Switching tabs checks the new tab. This uses network data and battery.")
        }
    }

    private var updateStatus: some View {
        VStack(spacing: 3) {
            if stale {
                Label("Some readings are out of date", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("serverStale")
                if let readAt {
                    HStack(spacing: 5) {
                        Text("Last successful read").accessibilityIdentifier("lastGoodRead")
                        Text(readAt, format: .dateTime.hour().minute().second()).monospacedDigit()
                    }
                }
            }
            HStack(spacing: 6) {
                if updating { ProgressView().controlSize(.mini) }
                if updatesID != nil {
                    Text(stale ? "Retrying automatically" : "Automatic refresh")
                        .accessibilityIdentifier("serverUpdating")
                }
                if !stale, let readAt {
                    Text(readAt, format: .dateTime.hour().minute().second()).monospacedDigit()
                }
            }.foregroundStyle(.secondary)
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(stale ? Color.raidOrange.opacity(0.18) : Color.raidCard, in: .rect(cornerRadius: 16))
        .padding(.bottom, 6)
    }

    private var sessionBar: some View {
        HStack(spacing: 8) {
            Group {
                Button(action: change) {
                    Label("Switch server", systemImage: "arrow.left.arrow.right")
                        .font(.subheadline.weight(.medium))
                }.accessibilityIdentifier("serverDifferent")
            }
            Spacer(minLength: 0)
            if let run = updatesID {
                Button { stopUpdates(run) } label: {
                    Image(systemName: "stop.circle.fill").font(.title2).frame(width: 44, height: 44)
                }.accessibilityLabel("Stop automatic refresh").accessibilityIdentifier("stopServerUpdates")
            } else if beginUpdates != nil {
                Button { confirmingUpdates = true } label: {
                    Image(systemName: "play.circle").font(.title2).frame(width: 44, height: 44)
                }.accessibilityLabel("Start automatic refresh").accessibilityIdentifier("startServerUpdates")
            }
            if let refresh {
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 44, height: 44)
                        .background(Color.raidCard, in: Circle())
                }
                .accessibilityLabel("Refresh server data")
                .accessibilityHint(stored ? "Check the server again and read with the saved key." : "Confirm another read for this session.")
                .accessibilityIdentifier("serverRefresh")
            }
            #if DEBUG && targetEnvironment(simulator)
            if let simulateChange {
                Button(action: simulateChange) {
                    Image(systemName: "wifi.slash").frame(width: 44, height: 44)
                }.accessibilityLabel("Change network").accessibilityIdentifier("simulatePathChange")
            }
            #endif
            Group {
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                        .background(Color.raidCard, in: Circle())
                }.accessibilityLabel("Close").accessibilityIdentifier("serverClose")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let label { Text(verbatim: label).font(.subheadline).accessibilityIdentifier("activeProfile") }
                        Text(verbatim: value.name).font(.title.bold())
                            .accessibilityIdentifier("serverName")
                        Group {
                            Text(verbatim: "Unraid " + value.unraid).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    NavigationLink(value: ServerPage.alerts) {
                        Image(systemName: value.unread.items?.isEmpty == false ? "bell.badge.fill" : "bell")
                            .frame(width: 46, height: 46).background(Color.raidCard, in: Circle())
                    }.accessibilityLabel("Alerts").accessibilityIdentifier("serverAlerts")
                    Group {
                        NavigationLink(value: ServerPage.tabs) {
                            Image(systemName: "slider.horizontal.3")
                                .frame(width: 46, height: 46).background(Color.raidCard, in: Circle())
                        }.accessibilityLabel("Navigation bar").accessibilityIdentifier("serverTabs")
                    }
                }
                if stored {
                    Text("Profile saved on this device").font(.subheadline)
                        .accessibilityIdentifier("profileSaved")
                }
                Group {
                    HStack {
                        Label(viewOnly ? "View only" : "Server access", systemImage: viewOnly ? "eye" : "server.rack")
                        Spacer()
                        if let readAt { Text(readAt, format: .dateTime.day().month().hour().minute()) }
                    }.font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    #if DEBUG && targetEnvironment(simulator)
                    if SimulatorServer.enabled { Text("Offline simulation").font(.caption).foregroundStyle(.secondary) }
                    #endif
                }
                Summary(origin: .server, value: value, layout: DashboardLayout()) { _ in
                    navigation[.storage] = []
                    storage = Storage.Selection()
                    area = .storage
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .background(Color.raidBackground)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var management: some View {
        List {
            Section("Services") {
                if value.canReadNetwork {
                    NavigationLink(value: ServerPage.network) { Label("Network", systemImage: "network") }
                        .accessibilityIdentifier("serverInterfaces")
                }
                if let power = value.power {
                    NavigationLink(value: ServerPage.power(power.name)) { Label("UPS battery", systemImage: "battery.75percent") }
                        .accessibilityIdentifier("serverPower")
                }
                NavigationLink(value: ServerPage.shares) { Label("Shares", systemImage: "folder") }
                    .accessibilityIdentifier("serverShares")
                NavigationLink(value: ServerPage.alerts) { Label("Alerts", systemImage: "bell") }
            }
            Section("Server access") {
                Toggle("View only", isOn: $viewOnly).accessibilityIdentifier("viewOnly")
                if !viewOnly && endpoint.url.scheme == "https" && value.controlAreas.count < ServerArea.allCases.count {
                    Text("Sign in again to request missing control permissions.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("Server") {
                LabeledContent("Name", value: value.name)
                LabeledContent("Profile", value: label ?? String(localized: "Guest"))
                LabeledContent("Unraid", value: value.unraid)
                if let api = value.api { LabeledContent("API", value: api) }
                Text(verbatim: endpoint.url.absoluteString).font(.callout.monospaced())
                    .accessibilityIdentifier("serverTarget")
            }
            Section("Array") {
                LabeledContent("Status") {
                    switch value.state {
                    case "STARTED": Text("Array running")
                    case "STOPPED": Text("Array stopped")
                    default: Text(verbatim: value.state)
                    }
                }
                LabeledContent("Free space", value: storageBytes(value.free))
                if let total = value.capacity, let used = value.used {
                    Meter(used: used, total: total)
                    Usage(used: used, total: total)
                } else {
                    LabeledContent("Used space", value: String(localized: "Unavailable"))
                }
            }
        }
        .navigationTitle("Manage")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Keep the selected route outside the navigation stack. During a recheck,
/// removing the stack also removes its old rows from the accessibility tree.
private struct CheckedTab<Content: View>: View {
    let waiting: Bool
    let area: DashboardArea
    let navigation: ServerNavigation
    @Binding var tabs: TabVisibility
    let openUsage: ((Overview.Service) -> Void)?
    let openLogs: ((Overview.Service) -> Void)?
    @State private var archive = false
    @ViewBuilder let content: () -> Content
    private var path: Binding<[ServerPage]> {
        Binding(get: { navigation[area] }, set: { navigation[area] = $0 })
    }

    var body: some View {
        if waiting {
            VStack(spacing: 12) {
                ProgressView()
                Text("Checking this tab…").accessibilityIdentifier("checkingTab")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.raidBackground)
        } else {
            NavigationStack(path: path) {
                content().navigationDestination(for: ServerPage.self) { page in
                    ServerDestination(page: page, navigation: navigation, tabs: $tabs, archive: $archive,
                                      openUsage: openUsage, openLogs: openLogs)
                }
            }
            .onChange(of: navigation[area].first) { _, page in
                if page != .alerts { archive = false }
            }
        }
    }
}

private struct ServerServices: View {
    let value: Overview
    let docker: Bool
    @State private var filter = ContainerCatalog.Filter.all
    @State private var query = ""

    var body: some View {
        let granted = docker ? value.canReadContainers : value.canReadVMs
        let available = docker ? value.dockerAvailable : value.vmsAvailable
        let items = docker ? value.containers : value.machines
        List {
            if !granted {
                Text("This profile lacks the required read permissions.").accessibilityIdentifier("serverDenied")
            } else if !available {
                Text("Services could not be loaded.")
            } else if items.isEmpty {
                Text("No entries")
            } else {
                RunningCount(services: items)
                if docker {
                    let catalog = ContainerCatalog(items, pins: [], query: query, filter: filter)
                    HStack {
                        Image(systemName: "magnifyingglass").imageScale(.small).foregroundStyle(.secondary)
                        TextField("Search containers", text: $query)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("serverSearch")
                        Picker("Filter", selection: $filter) {
                            ForEach(ContainerCatalog.Filter.allCases) { choice in
                                Text(verbatim: choice.label).tag(choice)
                            }
                        }.labelsHidden().accessibilityIdentifier("serverFilter")
                    }
                    if catalog.empty { Text("No container matches.") }
                    rows("Running containers", catalog.running)
                    rows("Stopped", catalog.stopped)
                } else {
                    rows("Virtual machines", items)
                }
            }
        }
        .navigationTitle(docker ? "Containers" : "VMs")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func rows(_ title: LocalizedStringKey, _ services: [Overview.Service]) -> some View {
        if !services.isEmpty {
            Section(title) {
                ForEach(services) { item in
                    NavigationLink(value: docker ? ServerPage.container(item.id) : ServerPage.machine(item.id)) {
                        if docker { ServiceLabel(service: item) }
                        else {
                            LabeledContent { Text(item.state.vmTitle).foregroundStyle(item.state.vmColor) }
                            label: { Text(verbatim: item.name) }
                        }
                    }
                    .accessibilityIdentifier((docker ? "serverContainer-" : "serverVM-") + item.id)
                }
            }
        }
    }
}
