// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI
import Observation

/// Owns the root route. Defaults contain only the selected opaque identifier
/// and address slot. Credentials, trust bindings and readings stay in Keychain.
@MainActor @Observable
final class ServerHome {
    enum Page { case starting, welcome, server, demo, locked }
    private(set) var page = Page.starting
    private(set) var target: ReadingTarget?
    private(set) var cached: LastRead?
    private(set) var connecting = false
    private(set) var issue: ProfileIssue?
    var menu = false
    var adding = false
    /// Gets a second address. The access screen takes it over once.
    var extending: SavedServer?
    /// Terminal, files, plugin and the rest beyond the API, for this target only.
    private(set) var tools: (any ServerTools)?
    /// The open terminal, files or power command of `tools`.
    let session = ToolSession()
    private var running = false
    private var generation = UUID()
    private var failures = 0
    private var tryingOther = false
    private var handled = false
    private let readProbe: ServerAccess.Probe

    /// What the dashboard shows: the current session, or the last readings of
    /// the same server while it is being asked again.
    struct Shown {
        let value: Overview
        let endpoint: ServerEndpoint
        let navigation: ServerNavigation
        let run: ServerUpdates?
        let readAt: Date?
        let live: Bool
    }
    private var held: Shown?
    /// A stopped run keeps the chart and locks every action by itself.
    private var lastRun: ServerUpdates?
    /// Stays the same while the same server is on screen.
    private(set) var dashboard = UUID()
    var area = DashboardArea.overview

    var shown: Shown? {
        if let value = access.value, let endpoint = access.endpoint {
            return Shown(value: value, endpoint: endpoint, navigation: access.navigation,
                         run: access.updates ?? lastRun, readAt: access.readAt ?? held?.readAt, live: true)
        }
        guard let held, issue == nil, access.issue == nil, access.review == nil, access.renewal == nil else { return nil }
        switch access.failure {
        case nil, .unavailable, .connectionLost, .resolution: return held
        default: return nil
        }
    }
    /// At least one new attempt failed. Otherwise the first one is running.
    var unreachable: Bool { failures > 0 }

    private func hold() {
        guard page == .server, target != nil, !adding, let value = access.value, let endpoint = access.endpoint,
              access.selected?.id == target?.server.id else { return }
        let pages = ServerNavigation(copying: access.navigation)
        pages.clearRates()
        held = Shown(value: value, endpoint: endpoint, navigation: pages, run: access.updates ?? lastRun,
                     readAt: access.readAt, live: false)
        access.pages = pages
    }

    private func endTools() {
        session.close()
        tools?.end()
        tools = nil
    }

    private func release() {
        held = nil
        lastRun = nil
        access.pages = nil
        endTools()
        area = .overview
        dashboard = UUID()
    }
    @ObservationIgnored private var work: Task<Void, Never>?
    private let defaults: UserDefaults
    private let preference: String
    let access: ServerAccess

    init(store: DeviceKeychain = .serverStore, defaults: UserDefaults = .standard,
         observe: ServerPathWatch.Source? = nil, readProbe: @escaping ServerAccess.Probe = ServerAccessScreen.probe) {
        self.readProbe = readProbe
        self.defaults = defaults
        preference = store.profileService + ".selection"
        access = ServerAccess(store: store, observe: observe, automaticEnrollment: true)
        access.willClear = { [weak self] in self?.hold() }
    }

    private func persist(_ target: ReadingTarget) {
        defaults.set(target.server.id.uuidString + (target.alternate ? ".1" : ".0"), forKey: preference)
    }

    func restore() async {
        stop()
        let token = generation
        page = .starting
        do {
            let rows = try await access.store.profiles()
            guard token == generation, !Task.isCancelled else { return }
            let prior = defaults.string(forKey: preference)
            let selected = rows.first { prior == $0.id.uuidString + ".0" || prior == $0.id.uuidString + ".1" }
            guard let profile = selected ?? rows.first else {
                defaults.removeObject(forKey: preference)
                page = .welcome
                return
            }
            let second = selected != nil && prior?.hasSuffix(".1") == true && profile.alternate != nil
            choose(try ReadingTarget(profile, alternate: second))
        } catch {
            guard generation == token, !Task.isCancelled else { return }
            issue = .from(error)
            page = .locked
        }
    }

    func choose(_ next: ReadingTarget) {
        stop()
        target = next
        tools = ServerToolbox.make(for: next)
        persist(next)
        page = .server
        start()
    }

    func add() {
        stop()
        adding = true
        page = .server
    }

    /// The profile now has another revision or address.
    func changed(_ server: SavedServer) {
        guard target?.server.id == server.id, let next = try? ReadingTarget(server, alternate: server.alternate != nil && target?.alternate == true) else { return }
        choose(next)
    }

    /// Opens the first step for a second address of this server.
    func addSecond(to server: SavedServer) {
        add()
        extending = server
    }

    func signInAgain() {
        guard let target else { return }
        let endpoint = target.endpoint
        add()
        access.select(endpoint)
        access.check(ServerAccessScreen.probe)
    }

    func demo() {
        stop()
        page = .demo
    }

    func stop() {
        pause()
        target = nil
        issue = nil
        menu = false
        adding = false
        extending = nil
        cached = nil
        failures = 0
        release()
    }

    func pause() {
        running = false
        generation = UUID()
        work?.cancel()
        work = nil
        tryingOther = false
        handled = false
        (tools as? ConnectedTools)?.pause()
        connecting = false
        access.reset()
    }

    func start() {
        guard page == .server, !running else { return }
        running = true
        if let target { reconnect(target, delay: .zero) }
    }

    func retry() {
        guard let target, running else { return }
        failures = 0
        tryingOther = false
        reconnect(target, delay: .zero)
    }

    private func reconnect(_ destination: ReadingTarget, delay: Duration) {
        generation = UUID()
        let token = generation
        work?.cancel()
        connecting = true
        issue = nil
        work = Task { [weak self] in
            guard let store = self?.access.store else { return }
            let saved = try? await (store as? any ReadingArchive)?.lastRead(destination, now: Date())
            guard !Task.isCancelled, self?.generation == token else { return }
            self?.cached = saved
            if delay > .zero {
                self?.connecting = false
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard let self, self.generation == token, !Task.isCancelled, self.running,
                  self.target == destination else { return }
            self.connecting = true
            defer { if self.generation == token { self.connecting = false } }
            do {
                guard try await store.profiles().contains(destination.server) else { throw ProfileIssue.changed }
                guard self.generation == token, !Task.isCancelled else { return }
                self.handled = false
                try self.access.choose(destination.server, alternate: destination.alternate)
            } catch {
                if self.generation == token { self.cached = nil; self.issue = .from(error) }
                return
            }
            await self.access.check(self.readProbe)?.value
            guard self.generation == token, !Task.isCancelled else { return }
            if self.access.verified != nil { await self.access.read(.saved)?.value }
            guard self.generation == token, !Task.isCancelled else { return }
            // Two fast failures may coalesce into one SwiftUI observation.
            if let reason = self.access.failure { self.disconnected(reason) }
            else if self.access.review != nil || self.access.renewal != nil || self.access.issue != nil {
                self.cached = nil
                self.release()
            }
        }
    }

    func accepted() {
        guard page == .server, let server = access.selected, access.value != nil,
              let session = access.path, let next = try? ReadingTarget(server, alternate: access.usingAlternate) else { return }
        if target?.server.id != next.server.id { release() }
        if tools == nil || target != next {
            endTools()
            tools = ServerToolbox.make(for: next)
        }
        let history = lastRun?.cpuHistory ?? []
        target = next
        adding = false
        running = true
        cached = nil
        issue = nil
        failures = 0
        tryingOther = false
        handled = false
        if let path = access.toolsPath { (tools as? ConnectedTools)?.connected(path, probe: readProbe) }
        persist(next)
        access.startUpdates(session, area: area, probe: ServerAccessScreen.automaticProbe())
        access.updates?.continueHistory(history)
        lastRun = access.updates ?? lastRun
        held = nil
    }

    func disconnected(_ reason: ReadFailure) {
        guard let target, running, !adding, access.value == nil else { return }
        switch reason {
        case .unavailable, .connectionLost, .resolution:
            guard !handled else { return }
            handled = true
            if !tryingOther, access.review == nil, access.renewal == nil, access.issue == nil,
               let next = AutomaticRoute.fallback(after: reason, from: target) {
                tryingOther = true
                // Only a fresh read moves. Keep held pages and graph history.
                endTools()
                cached = nil
                self.target = next
                tools = ServerToolbox.make(for: next)
                reconnect(next, delay: .zero)
                return
            }
            tryingOther = false
            failures = min(failures + 1, 5)
            reconnect(target, delay: ServerPollPlan.interval(5, failures: failures - 1))
        default:
            generation = UUID()
            work?.cancel()
            connecting = false
            cached = nil
            release()
        }
    }
}

private extension ServerArea {
    var title: LocalizedStringKey {
        switch self {
        case .array: "Array"
        case .docker: "Containers"
        case .vms: "VMs"
        case .notifications: "Alerts"
        }
    }
}

struct ServerMenu: View {
    let home: ServerHome
    private enum Removal { case server(SavedServer), second(SavedServer) }
    @State private var removal: Removal?
    @State private var renaming: SavedServer?
    @State private var servers: [SavedServer] = []
    @State private var error: ProfileIssue?
    @Environment(\.scenePhase) private var lifecycle

    private func choose(_ server: SavedServer, second: Bool) {
        guard lifecycle == .active, let next = try? ReadingTarget(server, alternate: second) else { return }
        // The same server needs no new connection.
        if next == home.target, home.shown != nil { home.menu = false } else { home.choose(next) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error { Text(error.message).font(.raidBody).foregroundStyle(Color.raidBad) }
                    SectionTitle("Saved servers")
                    ForEach(servers) { server in
                        VStack(alignment: .leading, spacing: 18) {
                            HStack(spacing: 6) {
                                Button { choose(server, second: false) } label: {
                                    row(Text(verbatim: server.name), server.alternate == nil ? nil : server.origin,
                                        "server.rack", active: home.target?.server.id == server.id && home.target?.alternate != true)
                                }.accessibilityIdentifier("switchProfile")
                                options(server)
                            }
                            if let other = server.alternate {
                                Button { choose(server, second: true) } label: {
                                    row(Text("Second address"), other.origin, "globe",
                                        active: home.target?.server.id == server.id && home.target?.alternate == true)
                                }
                            }
                        }.raidCard()
                    }
                    Button { home.add() } label: { PillLabel(title: "Add server", symbol: "plus") }
                        .accessibilityIdentifier("addServer")
                    VStack(alignment: .leading, spacing: 18) {
                        NavigationLink { LiveSettings(home: home) } label: {
                            IconRow(Text("Settings"), nil) { IconDisc(symbol: "gearshape") }
                        }.accessibilityIdentifier("serverSettings")
                        Button { home.demo() } label: {
                            IconRow(Text("Demo server"), Text("Sample data, no connection")) { IconDisc(symbol: "play") }
                        }.accessibilityIdentifier("selectDemo")
                    }.raidCard().padding(.top, 8)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Gutter.page).padding(.vertical, 12)
            }
            .background(Color.raidBackground).foregroundStyle(Color.raidText)
            .navigationTitle("Switch server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { home.menu = false } }
            .task { await reload() }
        }
        .sheet(item: $renaming, onDismiss: { Task { await renamed() } }) { ProfileRenameScreen(server: $0, store: home.access.store) }
        .alert(question, isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), presenting: removal) { item in
            Button("Remove", role: .destructive) { remove(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            switch item {
            case .server: Text("The key is deleted from this iPhone. It stays valid on the server until you delete it there.")
            case .second: Text("Only the second address and its local key will be removed. The primary address stays available.")
            }
        }
        .coveredWhenInactive()
    }

    private var question: Text {
        switch removal {
        case .server(let server): Text("Remove \(server.name)?")
        default: Text("Remove second address?")
        }
    }

    private func options(_ server: SavedServer) -> some View {
        Menu {
            Button("Rename", systemImage: "pencil") { renaming = server }
            if server.alternate == nil {
                Button("Add second address", systemImage: "globe") { home.addSecond(to: server) }
                    .accessibilityIdentifier("addAlternate")
            } else {
                Button("Remove second address", systemImage: "globe", role: .destructive) { removal = .second(server) }
            }
            Button("Remove server", systemImage: "trash", role: .destructive) { removal = .server(server) }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.raidMuted)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("More for \(server.name)").accessibilityIdentifier("serverOptions")
    }

    private func reload() async {
        do { servers = try await home.access.store.profiles() }
        catch { if !Task.isCancelled { self.error = .from(error) } }
    }

    /// A rename replaces the revision, so an open connection has to follow.
    private func renamed() async {
        await reload()
        if let active = home.target, let now = servers.first(where: { $0.id == active.server.id }), now != active.server { home.changed(now) }
    }

    private func remove(_ item: Removal) {
        guard lifecycle == .active else { return }
        error = nil
        Task {
            do {
                switch item {
                case .second(let server):
                    home.changed(try await home.access.store.changeAlternate(server, .detach))
                case .server(let server):
                    try await home.access.store.removeProfile(server)
                    await ServerToolbox.forget(server)
                    if home.target?.server.id == server.id { await home.restore(); return }
                }
            } catch { self.error = .from(error) }
            await reload()
        }
    }

    private func row(_ title: Text, _ text: String?, _ symbol: String, active: Bool) -> some View {
        IconRow(title: title, text: text.map { Text(verbatim: $0) }) {
            IconDisc(symbol: symbol)
        } trailing: {
            if active {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.ink)
                    .frame(width: 32, height: 32).background(Color.raidOrange, in: Circle())
            }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Before the first answer after a start: the same page shape with the last
/// saved numbers, so nothing jumps when the live readings arrive.
struct ServerReconnect: View {
    let home: ServerHome
    let target: ReadingTarget

    private var record: LastRead? {
        guard home.issue == nil, home.access.issue == nil, let record = home.cached,
              record.valid(for: target, now: Date()) else { return nil }
        return record
    }
    private var problem: Text? {
        if let issue = home.issue ?? home.access.issue { return Text(issue.message) }
        if let failure = home.access.failure { return Text(failure.serverMessage) }
        return nil
    }

    var body: some View {
        let connecting = home.connecting || problem == nil
        LivePage(title: Text(verbatim: target.server.name), titleID: "reconnectName",
                 subtitle: connecting ? Text("Connecting…") : Text("No connection"), subtitleID: "reconnecting",
                 switchServer: { home.menu = true }) {
            EmptyView()
        } content: {
            if !connecting, let problem {
                VStack(spacing: 16) {
                    VStack(spacing: 8) {
                        IconDisc(symbol: "wifi.slash", fill: .raidOrange, tint: .ink, size: 72).padding(.bottom, 8)
                        problem.font(.raidBody).multilineTextAlignment(.center).accessibilityIdentifier("serverFailure")
                    }
                    Button { home.retry() } label: { PillLabel(title: "Try again", symbol: "arrow.clockwise") }
                    Button { home.signInAgain() } label: { SoftLabel(title: "Sign in again", symbol: "key") }
                }
                .buttonStyle(.plain).raidCard(padding: 24)
            }
            if !connecting, let wake = home.tools?.wake { WakeCard(model: wake, server: target.server.name) }
            if let record {
                Text("Values from \(Moment.text(record.earliest))").font(.raidSmall).foregroundStyle(Color.raidMuted)
                    .accessibilityIdentifier("lastGoodRead")
                saved(record)
            } else if connecting {
                ProgressView().controlSize(.large).tint(.raidOrange).frame(maxWidth: .infinity).padding(.top, 80)
            }
        }
        .environment(\.liveStatus, LiveStatus(updatingSince: connecting ? record?.earliest : nil,
                                              retry: { home.retry() }, refresh: { home.retry() }))
        .foregroundStyle(Color.raidText)
        .privacySensitive()
    }

    @ViewBuilder private func saved(_ record: LastRead) -> some View {
        if let free = record.free {
            VStack(alignment: .leading, spacing: 0) {
                Text("Free in the array").font(.raidLabel).foregroundStyle(Color(red: 1, green: 0.89, blue: 0.81))
                Text(verbatim: storageBytes(free)).font(.raid(50, .semibold, relativeTo: .largeTitle)).tracking(-1.5)
            }
            .foregroundStyle(.white).padding(24)
            .frame(maxWidth: .infinity, minHeight: 350, alignment: .bottomLeading)
            .background {
                let shade = Color(red: 20 / 255, green: 9 / 255, blue: 5 / 255)
                ServerArt(motif: .tower).overlay {
                    LinearGradient(stops: [.init(color: shade.opacity(0), location: 0.3),
                                           .init(color: shade.opacity(0.9), location: 0.8)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
            .clipShape(.rect(cornerRadius: 36))
        }
        HStack(spacing: 12) {
            if let cpu = record.cpu {
                Fact(label: Text("CPU"), value: Text(verbatim: "\(Int(cpu.rounded())) %")).raidCard(padding: 18)
            }
            if let total = record.memoryTotal, let available = record.memoryAvailable {
                Fact(label: Text("RAM"), value: Text(verbatim: DockerStats.bytes(total - available))).raidCard(padding: 18)
            }
        }
        HStack(spacing: 12) {
            if let count = record.containers {
                Fact(label: Text("Containers"), value: Text("\(count.running) of \(count.total) running")).raidCard(padding: 18)
            }
            if let count = record.machines {
                Fact(label: Text("VMs"), value: Text("\(count.running) of \(count.total) running")).raidCard(padding: 18)
            }
        }
    }
}

struct LiveSettings: View {
    let home: ServerHome
    /// Closes the settings and opens the list of servers.
    var manage: (() -> Void)?
    @AppStorage("server.viewOnly") private var viewOnly = false
    @AppStorage("theme") private var theme: AppTheme = .system
    @State private var plugin = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let manage {
                    SectionTitle("Server")
                    Button(action: manage) {
                        IconRow(Text("Saved servers"), Text("Switch, rename, second address, remove")) { IconDisc(symbol: "server.rack") }
                            .raidCard()
                    }.accessibilityIdentifier("manageServers")
                }

                SectionTitle("Security").padding(.top, 8)
                VStack(alignment: .leading, spacing: 18) {
                    Toggle(isOn: $viewOnly) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("View only").font(.raidTitle)
                            Text("Hides every button that changes the server").font(.raidSmall).foregroundStyle(Color.raidMuted)
                        }
                    }.tint(.raidOrange).accessibilityIdentifier("viewOnly")
                    LockSetting()
                    if !viewOnly, let key = home.tools?.keyLogin {
                        KeyLoginSetting(model: key, server: home.target?.server.name ?? "")
                    }
                    if let value = home.access.value { permissions(value) }
                }.raidCard()

                VStack(alignment: .leading, spacing: 18) {
                    NavigationLink { NotificationSettings(home: home) } label: {
                        IconRow(Text("Notifications"), Text("Unraid warnings on this iPhone")) { IconDisc(symbol: "bell") }
                    }.accessibilityIdentifier("liveNotifications")
                    if let model = home.tools?.plugin {
                        Button { plugin = true } label: {
                            IconRow(Text("Raidboard plugin"), pluginText(model.state)) { IconDisc(symbol: "puzzlepiece.extension") }
                        }.accessibilityIdentifier("livePlugin")
                    }
                }.raidCard()

                SectionTitle("Appearance").padding(.top, 8)
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Theme", selection: $theme) {
                        Text("System").tag(AppTheme.system)
                        Text("Light").tag(AppTheme.light)
                        Text("Dark").tag(AppTheme.dark)
                    }.pickerStyle(.segmented)
                    NavigationLink { OverviewEditor(plugin: home.tools?.plugin != nil) } label: {
                        IconRow(Text("Overview"), Text("Choose and reorder sections")) { IconDisc(symbol: "slider.horizontal.3") }
                    }.accessibilityIdentifier("overviewLayout")
                    NavigationLink { LanguageScreen() } label: {
                        IconRow(Text("Language"), LanguageStore.shared.choice.name) { IconDisc(symbol: "globe") }
                    }.accessibilityIdentifier("liveLanguage")
                    NavigationLink { LiveTabsEditor() } label: {
                        IconRow(Text("Navigation bar"), Text("Choose visible tabs")) { IconDisc(symbol: "eye") }
                    }.accessibilityIdentifier("liveNavigation")
                }.raidCard()

                SectionTitle("About").padding(.top, 8)
                AboutCard()
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Gutter.page).padding(.vertical, 12)
        }
        .background(Color.raidBackground).foregroundStyle(Color.raidText)
        .navigationTitle(String(localized: "Settings")).navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $plugin) {
            if let tools = home.tools {
                ToolHost(page: .plugin, tools: tools, session: home.session, server: home.target?.server.name ?? "",
                         containers: home.access.value?.containers ?? [])
            }
        }
        // The open page belonged to the address or server before.
        .onChange(of: home.tools.map { ObjectIdentifier($0) }) { plugin = false }
    }

    private func pluginText(_ state: PluginStage) -> Text {
        switch state {
        case .ready(let page): Text("Installed, version \(page.version)")
        case .missing: Text("Not installed")
        default: Text("Optional add-on for Unraid with more functions")
        }
    }

    /// Only named when something is missing. A complete grant needs no list.
    @ViewBuilder private func permissions(_ value: Overview) -> some View {
        let missing = ServerArea.allCases.filter { !value.controlAreas.contains($0) }
        if missing.isEmpty {
            IconRow(title: Text("Control permissions"), text: Text("All granted")) {
                IconDisc(symbol: "checkmark", tint: .raidGood)
            } trailing: { EmptyView() }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(missing, id: \.self) { area in
                    HStack {
                        Text(area.title).font(.raidTitle)
                        Spacer()
                        Text("Not granted").font(.raidSmall).foregroundStyle(Color.raidMuted)
                    }
                }
                Text("Sign in again to request missing control permissions.").font(.raidSmall).foregroundStyle(Color.raidMuted)
                Button { home.signInAgain() } label: { SoftLabel(title: "Sign in again", symbol: "key") }
                    .accessibilityIdentifier("requestControl")
            }
        }
    }
}

private struct LiveTabsEditor: View {
    @AppStorage("live.tabs") private var tabs = TabVisibility()
    @Environment(\.dismiss) private var dismiss
    var body: some View { TabEditor(tabs: $tabs, close: { dismiss() }) }
}
