// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import CryptoKit
import SwiftUI

/// A profile owns its pins. Persist only digests of the profile UUID and
/// container name so replacement during update retains the pin.
enum ServerPins {
    static func key(_ profile: UUID, _ name: String) -> String {
        let hash = SHA256.hash(data: Data((profile.uuidString + "\n" + name).utf8))
        return "docker.pin." + Data(hash).base64EncodedString()
    }
}

struct LiveContainers: View {
    let home: ServerHome
    let run: ServerUpdates?
    let value: Overview
    @AppStorage("server.viewOnly") private var viewOnly = false
    @State private var query = ""
    @State private var filter = ContainerCatalog.Filter.all
    @State private var selected: [Overview.Service]?
    @State private var pins: Set<String> = []
    @State private var order = ContainerOrder()

    private var allowed: Bool {
        !viewOnly && value.canReadContainers && value.dockerAvailable && value.controlAreas.contains(.docker)
    }
    private var ready: Bool { run.map { !$0.executing && $0.ready(for: .checkForUpdates) } ?? false }
    private var catalog: ContainerCatalog {
        ContainerCatalog(value.containers, pins: pins, query: query, filter: filter)
    }
    private func reloadPins() {
        guard let profile = home.target?.server.id else { return }
        pins = Set(value.containers.filter {
            UserDefaults.standard.bool(forKey: ServerPins.key(profile, $0.name))
        }.map(\.id))
    }

    private var title: Text {
        guard let selected else { return Text("Containers") }
        return selected.count == 1 ? Text("1 selected") : Text("\(selected.count) selected")
    }
    private var subtitle: Text? {
        if selected != nil { return Text("Tap containers to choose them") }
        guard value.canReadContainers, value.dockerAvailable else { return nil }
        return Text("\(value.containers.filter(\.running).count) of \(value.containers.count) running")
    }

    var body: some View {
        let rows = catalog
        let readings = Dictionary(rows.running.compactMap { item in
            home.stats(for: item, run).map { (item.id, $0.cpuPercent) }
        }, uniquingKeysWith: max)
        LivePage(title: title, subtitle: subtitle) {
            if allowed && !value.containers.isEmpty {
                Button { selected = selected == nil ? [] : nil } label: {
                    RoundLabel(symbol: selected == nil ? "checkmark.circle" : "xmark")
                }
                .accessibilityLabel(selected == nil ? "Select several" : "Done")
                .disabled(!ready && selected == nil).accessibilityIdentifier("serverSelect")
            }
        } content: {
            if !value.canReadContainers {
                MessageCard(symbol: "lock", text: Text("This profile lacks the required read permissions."))
                    .accessibilityIdentifier("serverDenied")
            } else if !value.dockerAvailable {
                MessageCard(symbol: "shippingbox", text: Text("Services could not be loaded."))
            } else if value.containers.isEmpty {
                MessageCard(symbol: "shippingbox", text: Text("No entries"))
            } else {
                search
                if !rows.searching && selected == nil { updates(rows.updates) }
                if rows.empty { MessageCard(symbol: "magnifyingglass", text: Text("No container matches.")) }
                group("Pinned", rows.pinned)
                group("Running containers", order.apply(rows.running), sorted: !readings.isEmpty)
                group("Stopped", rows.stopped)
            }
            AccessHint(home: home, value: value, area: .docker)
        }
        .safeAreaInset(edge: .bottom) {
            if let selected, !selected.isEmpty, allowed { batch(selected) }
        }
        .onAppear { reloadPins() }
        .onChange(of: rows.running, initial: true) { _, items in order.record(items, readings: readings) }
        .onChange(of: readings) { _, samples in order.record(rows.running, readings: samples) }
        .onChange(of: value.containers) { _, items in
            reloadPins()
            selected = selected?.filter { item in items.contains(where: item.sameTarget) }
        }
        .onChange(of: allowed && !home.access.stale && run?.executing == false) { _, active in
            if !active { selected = nil }
        }
        .onChange(of: query) { _, _ in selected = nil }
        .onChange(of: filter) { _, _ in selected = nil }
        .onDisappear { selected = nil }
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.raidMuted).accessibilityHidden(true)
            TextField("Search containers", text: $query)
                .font(.raidBody)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .accessibilityIdentifier("serverSearch")
            Menu {
                Picker("Filter", selection: $filter) {
                    ForEach(ContainerCatalog.Filter.allCases) { choice in
                        Text(verbatim: choice.label).tag(choice)
                    }
                }
            } label: {
                RoundLabel(symbol: "line.3.horizontal.decrease", fill: filter == .all ? .raidSoft : .raidOrange,
                           tint: filter == .all ? .raidText : .ink, size: 46)
            }
            .accessibilityLabel("Filter").accessibilityValue(Text(verbatim: filter.label))
            .accessibilityIdentifier("serverFilter")
        }
        .padding(.leading, 20).padding(5).padding(.leading, -5)
        .background(Color.raidCard, in: Capsule())
        .shadow(color: .black.opacity(0.05), radius: 12, y: 5)
    }

    @ViewBuilder private func updates(_ items: [Overview.Service]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Group {
                            if items.count == 1 { Text("1 update ready") }
                            else { Text("\(items.count) updates ready") }
                        }.font(.raid(22, .semibold, relativeTo: .title2)).tracking(-0.3)
                        names(items).font(.raidLabel).opacity(0.85)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: -12) {
                        ForEach(items.prefix(3)) { item in
                            ContainerIcon(item: item, circle: true)
                                .padding(3).background(Color.raidOrange, in: Circle())
                        }
                    }
                }
                if allowed {
                    ActionControl(run: run, action: items.count == 1 ? .containers(.update, items) : .updateAll(items)) {
                        PillLabel(title: items.count == 1 ? "Update now" : "Update all", symbol: "arrow.down.to.line", look: .dark)
                    }
                }
            }
            .foregroundStyle(Color.ink)
            .padding(20)
            .background(Color.raidOrange, in: .rect(cornerRadius: 32))
        }
        if allowed {
            VStack(spacing: 8) {
                ActionControl(run: run, action: .checkForUpdates) {
                    SoftLabel(title: "Check for updates", symbol: "arrow.clockwise", fill: .raidCard)
                }
                if let time = run?.checkedAt {
                    Text("Last checked at \(Moment.text(time))").font(.raidSmall).foregroundStyle(Color.raidMuted)
                }
            }
        }
    }

    private func names(_ items: [Overview.Service]) -> Text {
        switch items.count {
        case 1: Text(verbatim: items[0].name)
        case 2: Text("\(items[0].name) and \(items[1].name)")
        default: Text("\(items[0].name), \(items[1].name) and \(items.count - 2) more")
        }
    }

    @ViewBuilder private func group(_ label: LocalizedStringKey, _ items: [Overview.Service],
                                    sorted: Bool = false) -> some View {
        if !items.isEmpty {
            HStack {
                SectionTitle(label)
                if sorted { Text("by CPU").font(.raidSmall).foregroundStyle(Color.raidMuted) }
            }.padding(.top, 8)
            ForEach(items) { item in
                if let selection = selected, allowed {
                    let included = selection.contains(where: item.sameTarget)
                    Button {
                        if included { selected = selection.filter { $0.id != item.id } }
                        else { selected = selection + [item] }
                    } label: {
                        row(item) {
                            Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 26)).foregroundStyle(included ? Color.raidOrange : .raidMuted)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(included ? .isSelected : [])
                    .accessibilityIdentifier("choose-" + item.id)
                } else {
                    NavigationLink(value: ServerPage.container(item.id)) { row(item) { Chevron() } }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("serverContainer-" + item.id)
                        .contextMenu {
                            if allowed { Button("Select several") { selected = [item] } }
                        }
                }
            }
        }
    }

    private func row<End: View>(_ item: Overview.Service, @ViewBuilder end: @escaping () -> End) -> some View {
        let on = item.running || item.state == .paused
        return IconRow(title: Text(verbatim: item.name), text: text(item),
                       tint: on ? .raidText : .raidMuted,
                       textTint: item.state == .crashed ? .raidBad : .raidMuted) {
            ContainerIcon(item: item, circle: false)
        } trailing: { end() }
    }

    private func text(_ item: Overview.Service) -> Text {
        let usage = home.stats(for: item, run).map { stats in
            let memory = DockerStats.used(stats.memUsage).map { DockerStats.bytes($0) } ?? DockerStats.percent(stats.memPercent)
            return DockerStats.percent(stats.cpuPercent) + " CPU, " + memory
        }
        let first = usage.map { Text(verbatim: $0) } ?? Text(item.state.containerTitle)
        return item.update ? Text("\(first), update available") : first
    }

    /// Only offers what changes at least one chosen container.
    private func batch(_ items: [Overview.Service]) -> some View {
        let kinds = DockerAction.allCases.filter { kind in items.contains(where: kind.applies) }
        return HStack(spacing: 4) {
            ForEach(kinds, id: \.self) { kind in
                let action = ServerAction.containers(kind, items.filter(kind.applies))
                ActionControl(run: run, action: action) {
                    VStack(spacing: 4) {
                        Image(systemName: action.symbol).font(.system(size: 18, weight: .medium))
                        Text(kind == .update ? "Update" : action.label)
                            .font(.raid(12, .medium, relativeTo: .caption2)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                }
            }
        }
        .padding(8)
        .background(Color.raidCard, in: .rect(cornerRadius: 32))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
        .frame(maxWidth: 420).padding(.horizontal, 16).padding(.bottom, Gutter.navigation + 4)
        .frame(maxWidth: .infinity)
    }
}

extension Overview.Service.State {
    var containerTitle: LocalizedStringKey {
        switch self {
        case .running: "Running"
        case .stopped: "Stopped"
        case .paused: "Paused"
        case .crashed: "Crashed"
        case .unknown: "Unknown"
        }
    }
    var containerColor: Color {
        switch self {
        case .running: .raidGood
        case .paused: .raidWarning
        case .crashed: .raidBad
        case .stopped, .unknown: .raidMuted
        }
    }
}

/// Page with a coloured head. The content sits on a sheet above it.
struct HeroPage<Head: View, Content: View>: View {
    let title: String
    let fill: Color
    @ViewBuilder let head: () -> Head
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(spacing: -32) {
                head().frame(maxWidth: .infinity).frame(height: 220)
                    .background(alignment: .bottom) { fill.frame(height: 1200) }
                VStack(alignment: .leading, spacing: 24) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Gutter.page).padding(.top, 26).padding(.bottom, 24)
                    .background(Color.raidBackground, in: .rect(topLeadingRadius: 32, topTrailingRadius: 32))
            }
        }
        .aboveNavigation()
        .background(Color.raidBackground)
        .ignoresSafeArea(edges: .top)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
    }
}

struct LiveContainerPage: View {
    let home: ServerHome
    let run: ServerUpdates?
    let item: Overview.Service
    let value: Overview
    let openUsage: ((Overview.Service) -> Void)?
    let openLogs: ((Overview.Service) -> Void)?
    @AppStorage("server.viewOnly") private var viewOnly = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.openTool) private var openTool

    private var allowed: Bool { !viewOnly && value.controlAreas.contains(.docker) }

    var body: some View {
        let brand = ServiceBrand.find(item.name, image: item.image)
        HeroPage(title: item.name, fill: (brand ?? .unknown).color) {
            Group {
                if let brand {
                    Image("Container_" + brand.name).resizable().scaledToFit().frame(width: 92, height: 92)
                } else {
                    Text(verbatim: item.name.prefix(1).uppercased()).font(.raid(80, .semibold, relativeTo: .largeTitle))
                }
            }
            .foregroundStyle(.white).padding(.top, 36).accessibilityHidden(true)
        } content: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name).font(.raidScreen).tracking(-0.7).lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Text(item.state.containerTitle).font(.raidBody).foregroundStyle(item.state.containerColor)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if item.update {
                    if allowed {
                        ActionControl(run: run, action: .containers(.update, [item])) {
                            SoftLabel(title: "Update", symbol: "arrow.down.to.line", tint: .ink, fill: .raidOrange, wide: false)
                        }
                    } else { Text("Update available").font(.raidSmall).foregroundStyle(Color.raidWarning) }
                }
            }
            controls
            if item.running { usage }
            if item.running, let url = item.webUI {
                Link(destination: url) { PillLabel(title: "Open Web UI", symbol: "globe") }.buttonStyle(.plain)
            }
            VStack(spacing: 10) {
                if let profile = home.target?.server.id { PinButton(profile: profile, name: item.name) }
                if !viewOnly, home.tools?.offersTerminal == true {
                    Button { openTool(.log(id: item.id, name: item.name)) } label: {
                        SoftLabel(title: "Show full log", symbol: "doc.text.magnifyingglass", fill: .raidCard)
                    }.buttonStyle(.plain).accessibilityIdentifier("fullLog")
                }
                if let page = AdminPage.template(item) { AdminButton(home: home, page: page, style: .soft) }
            }
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle("Details")
                if let status = item.status { Detail("Status", status) }
                if let image = item.image { Detail("Image", image) }
                if !item.ports.isEmpty { Detail("Ports", item.ports.joined(separator: "\n")) }
                if let auto = item.autoStart { Detail("Auto-start", String(localized: auto ? "Yes" : "No")) }
            }
            if let openUsage {
                VStack(alignment: .leading, spacing: 14) {
                    SectionTitle("Storage use")
                    Text("The server measures all containers. Only this container’s values will be shown.")
                        .font(.raidSmall).foregroundStyle(Color.raidMuted)
                    Button { openUsage(item) } label: { SoftLabel(title: "Check storage use", symbol: "internaldrive") }
                        .buttonStyle(.plain).accessibilityIdentifier("serverMeasure")
                }
            }
            AccessHint(home: home, value: value, area: .docker)
        }
    }

    private var controls: some View {
        let kinds = allowed ? DockerAction.allCases.filter { $0 != .update && $0.applies(to: item) } : []
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(kinds, id: \.self) { kind in
                let action = ServerAction.containers(kind, [item])
                ActionControl(run: run, action: action) { round(action.symbol, action.label) }
            }
            if let openLogs {
                Button { openLogs(item) } label: { round("text.alignleft", "Logs") }
                    .buttonStyle(.plain).accessibilityIdentifier("serverLogs")
            }
            if item.running, !viewOnly, home.tools?.offersTerminal == true {
                Button { openTool(.terminal(.container(id: item.id, name: item.name))) } label: { round("terminal", "Terminal") }
                    .buttonStyle(.plain).accessibilityIdentifier("containerTerminal")
            }
        }
    }

    private func round(_ symbol: String, _ label: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            RoundLabel(symbol: symbol, fill: .raidCard, size: 60)
            Text(label).font(.raid(14, .medium, relativeTo: .caption)).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity).contentShape(Rectangle())
    }

    private var usage: some View {
        let stats = home.stats(for: item, run)
        let source = home.tools?.usage
        let silent = stats == nil && run?.statsSilent == true && source?.stage != .open
        let memory = stats.map { DockerStats.used($0.memUsage).map { DockerStats.bytes($0) } ?? DockerStats.percent($0.memPercent) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                number("CPU", stats.map { DockerStats.percent($0.cpuPercent) }, "containerCPU", silent)
                number("RAM", memory, "containerRAM", silent)
            }
            if silent {
                Text(source == nil || viewOnly
                     ? "Unraid is not sending values for CPU and RAM. Its API service is probably stuck."
                     : "Unraid is not sending values for CPU and RAM. Its API service is probably stuck. Raidboard can read them over SSH instead.")
                    .font(.raidSmall).foregroundStyle(Color.raidMuted).accessibilityIdentifier("usageSilent")
                if source != nil, !viewOnly {
                    Button { openTool(.usage) } label: { SoftLabel(title: "Show values over SSH", symbol: "key") }
                        .buttonStyle(.plain).accessibilityIdentifier("usageSSH")
                }
            }
        }.raidCard(padding: 18)
    }

    private func number(_ label: LocalizedStringKey, _ value: String?, _ id: String, _ silent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.raidSmall).foregroundStyle(Color.raidMuted)
            Text(verbatim: value ?? (silent ? "–" : "…")).font(.raid(22, .semibold, relativeTo: .title2)).monospacedDigit()
                .accessibilityIdentifier(value == nil ? "" : id)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension ServerHome {
    /// From the API or, if that stays silent, over SSH.
    func stats(for item: Overview.Service, _ run: ServerUpdates?) -> DockerStats? {
        run?.stats(for: item) ?? tools?.usage?.reading(for: item)
    }
}

extension ServiceBrand {
    static let unknown = ServiceBrand(name: "", rgb: 0x44608C, aliases: [], systemOnly: false)
    var color: Color {
        Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct Detail: View {
    let label: LocalizedStringKey
    let value: String
    init(_ label: LocalizedStringKey, _ value: String) { self.label = label; self.value = value }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.raidSmall).foregroundStyle(Color.raidMuted)
            Text(verbatim: value).font(.raid(15, .semibold, relativeTo: .subheadline)).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct PinButton: View {
    @AppStorage private var pinned: Bool
    init(profile: UUID, name: String) {
        _pinned = AppStorage(wrappedValue: false, ServerPins.key(profile, name))
    }
    var body: some View {
        Button { pinned.toggle() } label: {
            SoftLabel(title: pinned ? "Unpin" : "Pin", symbol: pinned ? "pin.slash" : "pin", fill: .raidCard)
        }.buttonStyle(.plain).accessibilityIdentifier("serverPin")
    }
}
