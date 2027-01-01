// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// Root of a connected server. It stays on screen while the connection is
/// renewed. A stopped run locks every action until the server has answered.
struct LiveDashboard: View {
    let home: ServerHome
    let shown: ServerHome.Shown
    let openHistory: (() -> Void)?
    let openUsage: ((Overview.Service) -> Void)?
    let openLogs: ((Overview.Service) -> Void)?
    var simulateChange: (() -> Void)?

    @AppStorage("live.tabs") private var tabs = TabVisibility()
    @State private var settings = false
    @State private var managing = false
    @State private var tool: ToolPage?
    @State private var storage = Storage.Selection()
    @State private var waiting = false
    /// The server has answered since the app was opened. From then on
    /// refreshing is expected and not worth a line.
    @State private var settled = false
    @Environment(\.scenePhase) private var lifecycle

    private var run: ServerUpdates? { shown.run }

    /// Readings are on screen that the server has not confirmed yet.
    private var checking: Bool {
        guard shown.live, let run = home.access.updates else { return !home.unreachable }
        return run.checkingArea || (home.access.stale && !run.settled)
    }
    private var failed: Bool {
        guard shown.live, let run = home.access.updates else { return home.unreachable }
        return home.access.stale && run.settled && !run.checkingArea
    }

    private var status: LiveStatus {
        let since = run?.plan.confirmed(home.area) ?? shown.readAt
        return LiveStatus(
            updatingSince: waiting && checking ? since : nil, failedSince: since, failed: failed,
            retry: {
                guard lifecycle == .active else { return }
                if let run = home.access.updates { run.request() } else { home.retry() }
            },
            refresh: {
                guard lifecycle == .active else { return }
                if let run = home.access.updates { await run.request()?.value } else { home.retry() }
            })
    }

    private func jump(_ target: DashboardArea) {
        shown.navigation[target] = []
        home.area = target
    }

    var body: some View {
        DashboardTabs(area: Binding(get: { home.area }, set: { home.area = $0 }), tabs: tabs) { target in
            LiveTab(area: target, navigation: shown.navigation) {
                switch target {
                case .overview:
                    LiveOverview(home: home, run: run, value: shown.value, readAt: shown.readAt, jump: jump,
                                 settings: { settings = true })
                case .storage:
                    LiveStorage(home: home, run: run, value: shown.value, selection: storage, openHistory: openHistory)
                case .containers:
                    LiveContainers(home: home, run: run, value: shown.value)
                case .machines:
                    LiveMachines(home: home, run: run, value: shown.value)
                case .manage:
                    LiveManagement(home: home, run: run, value: shown.value, endpoint: shown.endpoint)
                }
            } destination: { page in
                LiveDestination(home: home, run: run, page: page, navigation: shown.navigation,
                                openUsage: openUsage, openLogs: openLogs)
            }
        }
        .overlay(alignment: .bottom) {
            if let run { ControlFeedback(run: run).padding(.bottom, Gutter.navigation + 6) }
        }
        #if DEBUG && targetEnvironment(simulator)
        .overlay(alignment: .topLeading) {
            if SimulatorServer.enabled, let simulateChange {
                Button(action: simulateChange) { Color.white.opacity(0.01).frame(width: 12, height: 12) }
                    .accessibilityLabel("Change network").accessibilityIdentifier("simulatePathChange")
            }
        }
        #endif
        .environment(\.liveStatus, status)
        .environment(\.openTool) { page in
            if lifecycle == .active, home.tools != nil { tool = page }
        }
        .environment(\.serverInterfaces, shown.value.interfaces)
        .environment(\.trafficMode, .active)
        .background(Color.raidBackground)
        .foregroundStyle(Color.raidText)
        .privacySensitive()
        .onChange(of: home.area) { _, area in
            if let run = home.access.updatesID { home.access.showArea(area, during: run) }
        }
        .onChange(of: lifecycle) { _, phase in if phase == .background { settled = false } }
        .onChange(of: shown.value.disks.map(\.id)) { _, ids in
            if let choice = storage.choice, !ids.contains(choice) { storage.choice = nil }
        }
        // A pass of a few tenths of a second does not need a notice. Later
        // only an unusually long one does, as the readings then really age.
        .task(id: checking) {
            waiting = false
            guard checking else { settled = true; return }
            try? await Task.sleep(for: settled ? .seconds(10) : .milliseconds(600))
            if !Task.isCancelled { waiting = true }
        }
        .fullScreenCover(item: $tool, onDismiss: { home.session.close() }) { page in
            if let tools = home.tools {
                ToolHost(page: page, tools: tools, session: home.session, server: shown.value.name, containers: shown.value.containers)
            }
        }
        // Another address or server brings other tools. The open page belonged to the old ones.
        .onChange(of: home.tools.map { ObjectIdentifier($0) }) { tool = nil }
        .sheet(isPresented: $settings, onDismiss: {
            if managing { managing = false; home.menu = true }
        }) {
            NavigationStack {
                LiveSettings(home: home, manage: { managing = true; settings = false }).toolbar {
                    Button("Done") { settings = false }.accessibilityIdentifier("closeSettings")
                }
            }.coveredWhenInactive()
        }
    }
}

private struct LiveTab<Content: View, Destination: View>: View {
    let area: DashboardArea
    let navigation: ServerNavigation
    @ViewBuilder let content: () -> Content
    @ViewBuilder let destination: (ServerPage) -> Destination

    var body: some View {
        NavigationStack(path: Binding(get: { navigation[area] }, set: { navigation[area] = $0 })) {
            content().navigationDestination(for: ServerPage.self, destination: destination)
        }
    }
}

/// An action with any look. It is locked whenever its run cannot send it.
struct ActionControl<Label: View>: View {
    let run: ServerUpdates?
    let action: ServerAction
    @ViewBuilder let label: () -> Label
    @Environment(\.scenePhase) private var lifecycle

    var body: some View {
        Button {
            guard lifecycle == .active else { return }
            run?.propose(action)
        } label: { label() }
        .buttonStyle(.plain)
        .accessibilityLabel(action.label)
        .accessibilityIdentifier(action.identifier)
        .disabled(run.map { $0.executing || !$0.ready(for: action) } ?? true)
    }
}

/// Why a page has no controls.
struct AccessHint: View {
    let home: ServerHome
    let value: Overview
    let area: ServerArea
    @AppStorage("server.viewOnly") private var viewOnly = false

    var body: some View {
        if viewOnly {
            Label("View only is on. Actions are hidden.", systemImage: "eye")
                .font(.raidSmall).foregroundStyle(Color.raidMuted)
        } else if !value.controlAreas.contains(area) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Sign in again to request missing control permissions.")
                    .font(.raidSmall).foregroundStyle(Color.raidMuted)
                Button { home.signInAgain() } label: { SoftLabel(title: "Sign in again", symbol: "key") }
                    .buttonStyle(.plain)
            }
            .raidCard()
        }
    }
}
