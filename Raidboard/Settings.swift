// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

enum AppTheme: String {
    case system, light, dark

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

enum Metric: String, CaseIterable {
    case cpu, temperature, memory, network, battery

    var label: LocalizedStringKey {
        switch self {
        case .cpu: "CPU"
        case .temperature: "CPU temperature"
        case .memory: "Memory"
        case .network: "Network"
        case .battery: "UPS battery"
        }
    }
}

/// A complete permutation with optional "-" for hidden rows. Never stores server data.
struct DashboardLayout: RawRepresentable, Equatable {
    private(set) var order = Metric.allCases
    private var hidden = Set<Metric>()
    var visible: [Metric] { order.filter { !hidden.contains($0) } }

    init() {}

    init?(rawValue: String) {
        let entries = rawValue.split(separator: ",", omittingEmptySubsequences: false)
        guard entries.count == Metric.allCases.count else { return nil }
        order = []
        for entry in entries {
            let disabled = entry.hasPrefix("-")
            guard let metric = Metric(rawValue: String(entry.dropFirst(disabled ? 1 : 0))),
                  !order.contains(metric) else { return nil }
            order.append(metric)
            if disabled { hidden.insert(metric) }
        }
    }

    var rawValue: String {
        order.map { (hidden.contains($0) ? "-" : "") + $0.rawValue }.joined(separator: ",")
    }

    mutating func toggle(_ metric: Metric) {
        if hidden.remove(metric) == nil { hidden.insert(metric) }
    }

    mutating func move(from offsets: IndexSet, to target: Int) {
        order.move(fromOffsets: offsets, toOffset: target)
    }
}

enum DashboardArea: String, CaseIterable {
    case overview, storage, containers, machines, manage

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Overview"
        case .storage: "Storage tab"
        case .containers: "Containers"
        case .machines: "VMs"
        case .manage: "Manage"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "house.fill"
        case .storage: "internaldrive.fill"
        case .containers: "shippingbox.fill"
        case .machines: "desktopcomputer"
        case .manage: "slider.horizontal.3"
        }
    }
}

/// Like Android, hiding an area only changes its tab. Direct routes stay available.
struct TabVisibility: RawRepresentable, Equatable {
    private var hidden = Set<DashboardArea>()

    init() {}

    init?(rawValue: String) {
        guard !rawValue.isEmpty else { return }
        for word in rawValue.split(separator: ",", omittingEmptySubsequences: false) {
            guard let area = DashboardArea(rawValue: String(word)), area != .overview,
                  hidden.insert(area).inserted else { return nil }
        }
    }

    var rawValue: String {
        DashboardArea.allCases.filter { hidden.contains($0) }.map(\.rawValue).joined(separator: ",")
    }

    func visible(_ area: DashboardArea, selected: DashboardArea = .overview) -> Bool {
        area == selected || !hidden.contains(area)
    }

    mutating func setVisible(_ visible: Bool, for area: DashboardArea) {
        guard area != .overview else { return }
        if visible { hidden.remove(area) } else { hidden.insert(area) }
    }
}

struct SettingsScreen: View {
    let profile: DemoProfile
    @Binding var layout: DashboardLayout
    @Binding var tabs: TabVisibility
    @Binding var theme: AppTheme
    let lock: () -> Void
    let close: () -> Void
    @State private var confirmLock = false
    @State private var plugin = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    group("Server") {
                        Text(verbatim: profile.name).font(.title3.bold())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                        NavigationLink {
                            SampleConnectionScreen(profile: profile)
                        } label: {
                            ManagementRow(title: "Connection check", subtitle: "Offline simulation", icon: "checkmark.shield")
                        }.accessibilityIdentifier("demoConnection")
                        if profile == .tower {
                            Button { plugin = true } label: {
                                ManagementRow(title: "Raidboard Plugin", subtitle: "Hardware and history", icon: "puzzlepiece.extension")
                            }.accessibilityIdentifier("settingsPlugin")
                        }
                    }
                    group("Security") {
                        Button { confirmLock = true } label: {
                            ManagementRow(title: "Simulate app lock", subtitle: "Offline simulation", icon: "lock")
                        }.accessibilityIdentifier("settingsLock")
                        Label("Demo · Read only", systemImage: "eye")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                    }
                    group("Appearance") {
                        Picker("Theme", selection: $theme) {
                            Text("System").tag(AppTheme.system)
                            Text("Light").tag(AppTheme.light)
                            Text("Dark").tag(AppTheme.dark)
                        }
                        .pickerStyle(.segmented)
                        .padding(.vertical, 10)
                        NavigationLink {
                            LayoutEditor(profile: profile, layout: $layout, close: close)
                        } label: {
                            ManagementRow(title: "Overview", subtitle: "Choose and reorder metrics", icon: "slider.horizontal.3")
                        }.accessibilityIdentifier("overviewLayout")
                        NavigationLink {
                            TabEditor(tabs: $tabs, close: close)
                        } label: {
                            ManagementRow(title: "Navigation bar", subtitle: "Choose visible tabs", icon: "rectangle.bottomthird.inset.filled")
                        }.accessibilityIdentifier("tabVisibility")
                        Label("Language follows the iOS app language.", systemImage: "globe")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                    }
                    group("About") {
                        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
                        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
                        let release = "Raidboard \(version) (\(build))"
                        LabeledContent("Version", value: release)
                            .font(.subheadline).padding(.vertical, 10)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Version")
                            .accessibilityValue(Text(verbatim: release))
                            .accessibilityIdentifier("appVersion")
                        NavigationLink {
                            CreditsScreen()
                        } label: {
                            ManagementRow(title: "Credits", subtitle: "Licenses", icon: "heart")
                        }.accessibilityIdentifier("settingsCredits")
                        NavigationLink {
                            DemoPrivacyScreen()
                        } label: {
                            ManagementRow(title: "Privacy", subtitle: "On this iPhone", icon: "hand.raised")
                        }.accessibilityIdentifier("settingsPrivacy")
                    }
                }
                .buttonStyle(.plain)
                .padding(18)
            }
            .background(Color.raidBackground)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close", action: close).accessibilityIdentifier("done") }
            .sheet(isPresented: $plugin) { PluginScreen(profile: profile) }
            .sheet(isPresented: $confirmLock) {
                SettingsConfirmation(title: "Simulate app lock", message: "This simulation uses no device passcode or biometrics.",
                                     profile: profile, key: "Lock", confirm: {
                    guard confirmLock else { return }
                    confirmLock = false
                    lock()
                }, cancel: { confirmLock = false })
            }
        }
    }

    private func group(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: content)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Color.raidCard, in: .rect(cornerRadius: 28))
        }
    }
}

private struct SettingsConfirmation: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let profile: DemoProfile
    let key: String
    let confirm, cancel: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(title).font(.title2.bold())
                Text(verbatim: profile.name).font(.headline)
                Text(message).foregroundStyle(.secondary)
                Button(title, action: confirm).buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("confirm" + key)
                Button("Cancel", role: .cancel, action: cancel)
                    .accessibilityIdentifier("cancel" + key)
            }
            .controlSize(.large).multilineTextAlignment(.center).padding(24)
            .frame(maxWidth: .infinity)
        }
        .presentationDetents([.medium, .large])
    }
}

private struct LayoutEditor: View {
    let profile: DemoProfile
    @Binding var layout: DashboardLayout
    let close: () -> Void
    @State private var pending: Reset?

    private struct Reset: Identifiable {
        let id = UUID()
        let previous: DashboardLayout
    }

    var body: some View {
        List {
            Section {
                ForEach(layout.order, id: \.self) { metric in
                    Toggle(metric.label, isOn: Binding(
                        get: { layout.visible.contains(metric) },
                        set: { enabled in
                            if enabled != layout.visible.contains(metric) { layout.toggle(metric) }
                        }))
                        .accessibilityIdentifier("show-" + metric.rawValue)
                }
                .onMove { layout.move(from: $0, to: $1) }
            } header: {
                Text(verbatim: profile.name)
            } footer: {
                Text("Drive warnings always stay visible.")
            }
            Button("Reset overview") { pending = Reset(previous: layout) }
                .accessibilityIdentifier("resetLayout")
        }
        .navigationTitle("Overview")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Button("Close", action: close).accessibilityIdentifier("done")
            }
        }
        .sheet(item: $pending) { request in
            SettingsConfirmation(title: "Reset overview", message: "Restore the original order and show all metrics?",
                                 profile: profile, key: "Reset", confirm: {
                guard pending?.id == request.id else { return }
                pending = nil
                if request.previous == layout { layout = DashboardLayout() }
            }, cancel: { pending = nil })
        }
    }
}

private struct TabEditor: View {
    @Binding var tabs: TabVisibility
    let close: () -> Void

    var body: some View {
        List {
            Section {
                ForEach(DashboardArea.allCases.filter { $0 != .overview }, id: \.self) { area in
                    Toggle(isOn: Binding(get: { tabs.visible(area) },
                                         set: { tabs.setVisible($0, for: area) })) {
                        Label(area.title, systemImage: area.symbol)
                    }
                    .accessibilityIdentifier("tab-" + area.rawValue)
                }
            } footer: {
                Text("Overview stays visible. A hidden tab remains available while you are using it.")
            }
            Button("Show all tabs") { tabs = TabVisibility() }
                .accessibilityIdentifier("restoreTabs")
        }
        .navigationTitle("Navigation bar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Close", action: close).accessibilityIdentifier("done") }
    }
}
