// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

@main
struct RaidboardApp: App {
    init() {
        WarningDelivery.shared.launch()
    }

    var body: some Scene {
        WindowGroup {
            StartScreen().background(WindowAppearance().frame(width: 0, height: 0))
        }
    }
}

// One setting for the presenting view and all its sheets. Applying independent
// color preferences to separate presentations could leave the dashboard behind.
private struct WindowAppearance: UIViewRepresentable {
    @AppStorage("theme") private var theme: AppTheme = .system

    final class Anchor: UIView {
        var style: UIUserInterfaceStyle = .unspecified {
            didSet { applyStyle() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyStyle()
        }

        private func applyStyle() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ view: Anchor, context: Context) {
        view.style = theme.style
    }
}

extension Color {
    static let raidOrange = Color(red: 1, green: 140 / 255, blue: 47 / 255)
    static let ink = Color(red: 28 / 255, green: 27 / 255, blue: 27 / 255)
}

struct StartScreen: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var lifecycle
    @AppStorage(AppLock.preference) private var locking = false
    @State private var lock = AppLock()
    @State private var home = ServerHome()
    @State private var credits = false

    var body: some View {
        Group {
            #if DEBUG && targetEnvironment(simulator)
            // Explicit regression harness for isolated session and transport
            // tests. The default simulator path uses the shipping root.
            if ProcessInfo.processInfo.arguments.contains("-RBManualSession") {
                ManualSessionStart()
            } else { guarded }
            #else
            guarded
            #endif
        }
        .onChange(of: lifecycle) { _, phase in
            // Already on the way back, while the content is still covered.
            if phase == .background { lock.left() } else { lock.returned(enabled: locking) }
        }
        // The locked page replaces the dashboard. A root connection must not outlive it.
        .onChange(of: lock.locked) { _, locked in if locked { home.session.close() } }
        .tint(scheme == .dark ? .raidOrange : Color(red: 0.67, green: 0.26, blue: 0.02))
        .environment(\.locale, .app)
    }

    /// Without a saved server there is nothing to protect.
    @ViewBuilder private var guarded: some View {
        if lock.locked, home.page == .starting || home.page == .server { LockScreen(lock: lock) } else { root }
    }

    @ViewBuilder private var root: some View {
        switch home.page {
        case .starting:
            ProgressView().task { await home.restore() }
        case .locked:
            VStack {
                if let issue = home.issue { Text(issue.message) }
                Button("Try again") { Task { await home.restore() } }
            }
        case .welcome:
            WelcomeScreen(open: { home.demo() }, credits: { credits = true }, server: { home.add() })
                .sheet(isPresented: $credits) {
                    NavigationStack {
                        CreditsScreen()
                            .toolbar { Button("Done") { credits = false }.accessibilityIdentifier("closeCredits") }
                    }
                    .presentationDetents([.medium, .large])
                }
        case .server:
            ServerAccessScreen(home: home)
        case .demo:
            Dashboard { Task { await home.restore() } }
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct ManualSessionStart: View {
    @Environment(\.colorScheme) private var scheme
    @State private var demo = false
    @State private var credits = false
    @State private var server = false

    var body: some View {
        if demo {
            Dashboard { demo = false }
                .tint(scheme == .dark ? .raidOrange : Color(red: 0.67, green: 0.26, blue: 0.02))
        } else {
            WelcomeScreen(open: { demo = true }, credits: { credits = true }, server: { server = true })
                .sheet(isPresented: $server) {
                    ServerAccessScreen().tint(scheme == .dark ? .raidOrange : Color(red: 0.67, green: 0.26, blue: 0.02))
                }
                .sheet(isPresented: $credits) {
                    NavigationStack {
                        CreditsScreen()
                            .toolbar { Button("Done") { credits = false }.accessibilityIdentifier("closeCredits") }
                    }
                    .presentationDetents([.medium, .large])
                }
        }
    }
}

#endif

struct Dashboard: View {
    @Environment(\.scenePhase) private var lifecycle
    @State private var store = OverviewStore()
    @State private var profile: DemoProfile = .tower
    private typealias Area = DashboardArea
    @AppStorage("hiddenTabs") private var tabs = TabVisibility()
    @AppStorage("theme") private var theme: AppTheme = .system
    @State private var area: Area = .overview
    @State private var inbox: OverviewStore.InboxPresentation?
    @State private var containerRoot = UUID()
    @State private var machineRoot = UUID()
    @State private var showPractice = false
    @State private var showPlugin = false
    @State private var settings: OverviewStore.SettingsRequest?
    @AppStorage("metrics.tower") private var tower = DashboardLayout()
    @AppStorage("metrics.studio") private var studio = DashboardLayout()
    private var layout: Binding<DashboardLayout> { profile == .tower ? $tower : $studio }
    let close: () -> Void

    private func endDemo() {
        store.close()
        close()
    }

    private var closeButton: some View {
        let session = store.sessionID
        return Button("Close demo", systemImage: "xmark") {
            guard lifecycle == .active, store.canAccess, session == store.sessionID else { return }
            endDemo()
        }.accessibilityIdentifier("closeDemo")
    }

    private var dashboard: some View {
        Group {
            switch store.phase {
            case .loading:
                ProgressView("Loading sample data…")
            case .ready(let value):
                DashboardTabs(area: $area, tabs: tabs) { target in
                    switch target {
                    case .overview:
                        overview(value).id(store.storageRevision)
                    case .storage:
                        destination {
                            Storage(origin: .demo(profile), value: value,
                                    selection: Storage.Selection(forecast: forecastEntry?.revision == store.storageRevision
                                        ? forecastEntry?.target : nil))
                        }.id(storageRoot).id(store.storageRevision)
                    case .containers:
                        destination {
                            ContainerScreen(value: value, profile: profile, store: store)
                        }.id(containerRoot).id(store.containerRevision)
                    case .machines:
                        destination { MachineScreen(value: value, store: store) }
                            .id(machineRoot).id(store.machineRevision)
                    case .manage:
                        destination {
                            ManagementScreen(profile: profile, value: value) { [session = store.sessionID] target in
                                openManagement(target, session: session)
                            }
                        }.id(store.storageRevision)
                    }
                }
                .id(profile)
            case .failed(let reason):
                ContentUnavailableView {
                    Label("Couldn’t load the demo", systemImage: "exclamationmark.triangle")
                } description: {
                    switch reason {
                    case .invalid: Text("The sample data is incomplete or invalid.")
                    case .unavailable, .tls, .resolution, .tlsName, .tlsDate, .tlsPeriod, .tlsUsage, .tlsIssuer,
                        .connectionLost, .certificateChanged: Text("Sample data is unavailable. Try loading it again.")
                    case .partial: Text("Incomplete response. No data was applied.")
                    case .identity: Text("The response belongs to a different server.")
                    case .denied: Text("This profile lacks the required read permissions.")
                    case .unsupported: Text("This version requires Unraid 7.2 or later.")
                    }
                } actions: {
                    let session = store.sessionID
                    Button("Try again") {
                        guard lifecycle == .active else { return }
                        Task { await store.reload(for: session) }
                    }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("retry")
                    closeButton.labelStyle(.titleOnly)
                }
            }
        }
    }

    var body: some View {
        Group {
            if store.demoLock.locked {
                DemoLockScreen(close: endDemo)
            } else {
                dashboard
            }
        }
        .environment(store)
        .coveredWhenInactive(also: store.suspended)
        .sheet(item: $inbox) { presentation in
            NavigationStack {
                if case .ready(let value) = store.phase, store.sessionID == presentation.session {
                    List { AlertList(origin: .demo(profile), value: value) }
                        .navigationTitle("Alerts")
                        .toolbar {
                            Button("Close") { inbox = nil }.accessibilityIdentifier("closeAlerts")
                        }
                        .refreshable { await store.reload(for: presentation.session) }
                        .onAppear {
                            guard inbox?.id == presentation.id else { return }
                            store.openedAlerts(presentation)
                        }
                }
            }
            .coveredWhenInactive(also: !store.canAccess || store.sessionID != presentation.session)
        }
        .onChange(of: store.canPresentInbox) { _, available in
            if !available { inbox = nil }
        }
        .sheet(item: Binding(get: { store.updates.job }, set: { [shown = store.updates.job] value in
            if value == nil, let shown { store.cancelUpdate(shown) }
        })) { job in
            ContainerUpdatePanel(store: store, job: job)
        }
        .sheet(item: Binding(get: { store.machineDemo.pending }, set: { [shown = store.machineDemo.pending] value in
            if value == nil, let shown { store.cancelMachine(shown) }
        })) { request in
            MachineConfirmation(store: store, request: request)
        }
        .sheet(isPresented: $showPractice) {
            PracticeScreen(profile: profile, store: store)
                .id(store.sessionID).coveredWhenInactive(also: !store.canPractice)
        }
        .onChange(of: store.canPractice) { _, available in
            if !available { showPractice = false }
        }
        .sheet(isPresented: $showPlugin) {
            PluginScreen(profile: profile).coveredWhenInactive(also: !store.canAccess)
        }
        .sheet(item: $settings) { settingsPanel($0) }
        .onChange(of: settings.map { store.accepts($0) }) { _, allowed in
            if allowed == false { settings = nil }
        }
        .onChange(of: store.demoLock.locked) { _, locked in
            if locked {
                area = .overview
                dismissPanels()
            }
        }
        .onChange(of: lifecycle, initial: true) { _, state in
            if state == .active {
                store.resume(at: Date())
            } else {
                if state == .background { store.enterBackground() }
                else { store.suspend() }
                dismissPanels()
            }
        }
        .task(id: store.sessionID) { [session = store.sessionID] in
            await store.reload(for: session)
        }
    }

    private func settingsPanel(_ request: OverviewStore.SettingsRequest) -> some View {
        func current() -> Bool {
            lifecycle == .active && settings?.id == request.id && store.accepts(request)
        }
        func guarded<Value>(_ source: Binding<Value>) -> Binding<Value> {
            Binding(get: { source.wrappedValue }, set: { value in
                if current() { source.wrappedValue = value }
            })
        }
        return SettingsScreen(profile: request.profile,
                              layout: guarded(request.profile == .tower ? $tower : $studio),
                              tabs: guarded($tabs), theme: guarded($theme), lock: {
            guard current() else { return }
            settings = nil
            store.lockDemo(for: request.session)
        }, close: {
            if settings?.id == request.id { settings = nil }
        })
        .coveredWhenInactive(also: !current())
    }

    private func openManagement(_ target: ManagementDestination, session: UUID) {
        guard lifecycle == .active, area == .manage, store.canAccess, session == store.sessionID,
              profile == .tower, case .ready(let value) = store.phase, value.name == profile.name else { return }
        switch target {
        case .storage:
            forecastEntry = nil
            storageRoot = UUID()
            area = .storage
        case .containers:
            guard value.dockerAvailable else { return }
            containerRoot = UUID()
            area = .containers
        case .machines:
            guard value.vmsAvailable else { return }
            machineRoot = UUID()
            area = .machines
        case .plugin: showPlugin = true
        case .practice:
            guard store.canPractice else { return }
            showPractice = true
        case .settings: settings = store.settingsRequest(for: profile)
        }
    }

    private func dismissPanels() {
        inbox = nil
        showPractice = false
        showPlugin = false
        settings = nil
    }

    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var storageRoot = UUID()
    @State private var forecastEntry: (revision: UUID, target: Storage.Area)?

    private func overview(_ value: Overview) -> some View {
        let session = store.sessionID
        let revision = store.storageRevision
        let scrollHeader = verticalSize == .compact || textSize.isAccessibilitySize
        let unread = !store.newAlertIDs.isEmpty
        func current() -> Bool {
            guard lifecycle == .active, store.canAccess, session == store.sessionID,
                  case .ready = store.phase else { return false }
            return area == .overview
        }
        let subtitle: Text
        switch value.sampleUptimeDays {
        case 1: subtitle = Text("Unraid \(value.unraid), up for 1 day")
        case let days?: subtitle = Text("Unraid \(value.unraid), up for \(days) days")
        case nil: subtitle = Text(verbatim: "Unraid " + value.unraid)
        }
        let header = HStack(spacing: 10) {
            profileMenu {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: value.name)
                            .font(.title.bold()).tracking(-0.7)
                            .multilineTextAlignment(.leading)
                        Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    subtitle.font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: value.name))
            .accessibilityValue(subtitle)
            .accessibilityHint("Switch profile or open demo menu")
            Button {
                guard current() else { return }
                inbox = store.inboxPresentation
            } label: {
                Image(systemName: "bell")
                    .overlay(alignment: .topTrailing) {
                        if unread { Circle().fill(Color.raidOrange).frame(width: 9, height: 9) }
                    }
                    .frame(width: 48, height: 48).background(Color.raidCard, in: Circle())
            }
            .accessibilityLabel(unread ? Text("New warning") : Text("Alerts"))
            .accessibilityIdentifier(unread ? "newWarning" : "overviewAlerts")
            Button {
                if current() { settings = store.settingsRequest(for: profile) }
            } label: {
                Image(systemName: "gearshape")
                    .frame(width: 48, height: 48).background(Color.raidCard, in: Circle())
                    .contentShape(Circle())
            }
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("overviewSettings")
        }
        .font(.title3)
        .foregroundStyle(Color.primary)
        .tint(.primary)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.raidBackground)

        return NavigationStack {
            ScrollView {
                if scrollHeader { header }
                Summary(origin: .demo(profile), value: value, layout: layout.wrappedValue) { target in
                    guard current(), revision == store.storageRevision else { return }
                    forecastEntry = target.map { (revision, $0) }
                    storageRoot = UUID()
                    area = .storage
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 20)
            }
            .background(Color.raidBackground)
            .safeAreaInset(edge: .top, spacing: 0) { if !scrollHeader { header } }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await store.reload(for: session) }
        }
    }

    private func destination(@ViewBuilder content: () -> some View) -> some View {
        NavigationStack {
            content()
                .refreshable { [session = store.sessionID] in await store.reload(for: session) }
                .toolbar {
                    profileMenu {
                        HStack(spacing: 5) {
                            Image(systemName: "lock.fill").font(.caption)
                            Text("Demo")
                        }
                    }
                }
        }
    }

    private func profileMenu<Content: View>(@ViewBuilder label: () -> Content) -> some View {
        let session = store.sessionID
        func current() -> Bool {
            lifecycle == .active && store.canAccess && store.sessionID == session
        }
        return Menu {
            ForEach(DemoProfile.allCases.filter { $0 != profile }, id: \.self) { target in
                Button {
                    guard current(), store.switchTo(DemoReader(profile: target)) else { return }
                    dismissPanels()
                    area = .overview
                    profile = target
                } label: {
                    Label(target.name, systemImage: "server.rack")
                }.accessibilityIdentifier("switch-" + target.rawValue)
            }
            if profile == .tower {
                if store.canPractice {
                    Button("Practice actions", systemImage: "play.rectangle") {
                        if current(), store.canPractice { showPractice = true }
                    }
                    .accessibilityIdentifier("simulation")
                }
                Button("Raidboard Plugin", systemImage: "chart.xyaxis.line") { if current() { showPlugin = true } }
                    .accessibilityIdentifier("plugin")
            }
            Button("Settings", systemImage: "gearshape") { if current() { settings = store.settingsRequest(for: profile) } }
                .accessibilityIdentifier("settings")
            if area == .overview && store.canSimulateWarning {
                Button("Simulate warning", systemImage: "bell.badge") {
                    guard current() else { return }
                    Task { await store.simulateWarning(for: session) }
                }.accessibilityIdentifier("sampleWarning")
            }
            Button("Simulate loading error", systemImage: "exclamationmark.triangle") {
                if current() { store.simulateFailure() }
            }.accessibilityIdentifier("simulate")
            Button("Simulate app lock", systemImage: "lock") {
                if current() { store.lockDemo(for: session) }
            }.accessibilityIdentifier("lockDemo")
            closeButton
        } label: { label() }
        .accessibilityIdentifier("demoMenu")
    }
}

private struct PrivacyCover: ViewModifier {
    @Environment(\.scenePhase) private var lifecycle
    let extra: Bool

    func body(content: Content) -> some View {
        let hidden = lifecycle != .active || extra
        content
            .opacity(hidden ? 0 : 1)
            .accessibilityHidden(hidden)
            .allowsHitTesting(!hidden)
            .overlay {
                if hidden {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                        .overlay { Image(systemName: "lock.fill").font(.title).foregroundStyle(.secondary) }
                }
            }
    }
}

extension View {
    func coveredWhenInactive(also extra: Bool = false) -> some View {
        modifier(PrivacyCover(extra: extra))
    }
}
