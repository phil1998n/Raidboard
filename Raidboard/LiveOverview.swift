// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

enum OverviewArea: String, CaseIterable {
    case server, status, usage, parity, counts, network, ups, temperatures, hardware, plans

    var title: LocalizedStringKey {
        switch self {
        case .server: "Server"
        case .status: "Status"
        case .usage: "CPU and RAM"
        case .parity: "Parity check"
        case .counts: "Services"
        case .network: "Network"
        case .ups: "UPS battery"
        case .temperatures: "Temperatures"
        case .hardware: "Hardware"
        case .plans: "Planned actions"
        }
    }
}

struct OverviewLayout: RawRepresentable, Equatable {
    var order = OverviewArea.allCases
    var hidden: Set<OverviewArea> = []

    init() {}
    init?(rawValue: String) {
        order = []
        for field in rawValue.split(separator: ",", omittingEmptySubsequences: false) {
            let hide = field.hasPrefix("-")
            guard let area = OverviewArea(rawValue: String(field.dropFirst(hide ? 1 : 0))),
                  !order.contains(area) else { return nil }
            order.append(area)
            if hide { hidden.insert(area) }
        }
        // Sections added by an update go to the end, the saved order stays.
        guard !order.isEmpty else { return nil }
        order += OverviewArea.allCases.filter { !order.contains($0) }
    }
    /// Only offered while the server has the plugin for them.
    static let plugin: Set<OverviewArea> = [.hardware, .plans]

    var rawValue: String {
        order.map { (hidden.contains($0) ? "-" : "") + $0.rawValue }.joined(separator: ",")
    }
}

struct OverviewEditor: View {
    var plugin = false
    @AppStorage("live.layout") private var layout = OverviewLayout()
    private var offered: [OverviewArea] { layout.order.filter { plugin || !OverviewLayout.plugin.contains($0) } }

    var body: some View {
        List {
            Section {
                ForEach(offered, id: \.self) { item in
                    Toggle(item.title, isOn: Binding(get: { !layout.hidden.contains(item) }, set: { show in
                        if show { layout.hidden.remove(item) } else { layout.hidden.insert(item) }
                    })).accessibilityIdentifier("liveLayout-" + item.rawValue)
                }.onMove { from, to in
                    var order = offered
                    order.move(fromOffsets: from, toOffset: to)
                    layout.order = order + layout.order.filter { !order.contains($0) }
                }
            } footer: { Text("Drive warnings always stay visible.") }
            Button("Restore overview") { layout = OverviewLayout() }
        }
        .raidList()
        .navigationTitle("Overview").navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}

struct LiveOverview: View {
    let home: ServerHome
    let run: ServerUpdates?
    let value: Overview
    let readAt: Date?
    let jump: (DashboardArea) -> Void
    let settings: () -> Void
    @AppStorage("live.layout") private var layout = OverviewLayout()
    @AppStorage("server.viewOnly") private var viewOnly = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.liveStatus) private var status
    @Environment(\.openTool) private var openTool
    @ScaledMetric(relativeTo: .largeTitle) private var heroNumber = 50

    private func current(_ query: ServerQuery) -> Bool { run?.plan.failed(query) != true }

    var body: some View {
        LivePage(title: Text(verbatim: value.name), titleID: "serverName", subtitle: systemLine,
                 subtitleID: "serverUptime", switchServer: { home.menu = true }) {
            NavigationLink(value: ServerPage.alerts) {
                RoundLabel(symbol: "bell", dot: value.unread.items?.isEmpty == false)
            }
            .accessibilityLabel(value.unread.items?.isEmpty == false ? "New alerts" : "Alerts")
            .accessibilityIdentifier("serverAlerts")
            Button(action: settings) { RoundLabel(symbol: "gearshape") }
                .accessibilityLabel("Settings").accessibilityIdentifier("overviewSettings")
        } content: {
            if home.unreachable, let wake = home.tools?.wake { WakeCard(model: wake, server: value.name) }
            ForEach(layout.order, id: \.self) { item in
                if item == .status { problems }
                else if !layout.hidden.contains(item) { section(item) }
            }
            .buttonStyle(.plain)
        }
    }

    private var plugin: PluginPage? {
        guard case .ready(let page) = home.tools?.plugin?.state, !page.stale else { return nil }
        return page
    }

    private var systemLine: Text {
        guard let boot = value.bootedAt else { return Text(verbatim: "Unraid " + value.unraid) }
        let minutes = Int(max(0, (readAt ?? Date()).timeIntervalSince(boot)) / 60)
        let hours = minutes / 60, days = hours / 24
        if days == 1 { return Text("Unraid \(value.unraid), up for 1 day") }
        if days > 1 { return Text("Unraid \(value.unraid), up for \(days) days") }
        if hours == 1 { return Text("Unraid \(value.unraid), up for 1 hour") }
        if hours > 1 { return Text("Unraid \(value.unraid), up for \(hours) hours") }
        return Text("Unraid \(value.unraid), up for \(minutes) min")
    }

    @ViewBuilder private func section(_ area: OverviewArea) -> some View {
        switch area {
        case .server: server
        case .status: EmptyView()
        case .usage: usage
        case .parity:
            if value.parity.active {
                Button { jump(.storage) } label: { ParitySummary(check: value.parity).raidCard() }
            }
        case .counts: counts
        case .network:
            if current(.network), let network = primary {
                NavigationLink(value: ServerPage.network) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Network").font(.raidSection)
                                Text(verbatim: [network.name, network.address].compactMap(\.self).joined(separator: ", "))
                                    .font(.raidSmall).foregroundStyle(Color.raidMuted)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Chevron()
                        }
                        NetworkRates(row: network)
                    }.raidCard()
                }.accessibilityIdentifier("liveNetwork")
            }
        case .hardware:
            if let plugin, HardwareCard.shows(plugin) {
                Button { openTool(.plugin) } label: { HardwareCard(page: plugin) }
            }
        case .plans:
            if let plugin, plugin.works(.schedule), NextPlanCard.next(plugin) != nil {
                Button { openTool(.plans) } label: { NextPlanCard(page: plugin) }.accessibilityIdentifier("nextPlan")
            }
        case .ups:
            if current(.ups), let power = value.power, !powerProblem {
                NavigationLink(value: ServerPage.power(power.name)) { PowerSummary(power: power).raidCard() }
            }
        case .temperatures:
            if current(.temperatures), !value.thermals.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Temperatures").font(.raidSection)
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading),
                                        count: size.isAccessibilitySize ? 1 : min(3, value.thermals.count))
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                        ForEach(value.thermals) { sensor in
                            Fact(label: name(sensor), value: Text(verbatim: "\(Int(sensor.celsius.rounded())) °C"),
                                 tint: sensor.severity == 2 ? .raidBad : (sensor.severity == 1 ? .raidWarning : .raidText))
                        }
                    }
                }.raidCard()
            }
        }
    }

    private func name(_ sensor: ThermalReading) -> Text {
        switch sensor.kind {
        case .cpu: Text("CPU")
        case .gpu: Text("Graphics")
        case .board: Text("Motherboard")
        case .other: Text(verbatim: sensor.name)
        }
    }

    // MARK: Server

    private var server: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                if value.state == "STARTED" {
                    Text("Free in the array").font(.raidLabel)
                        .foregroundStyle(Color(red: 1, green: 0.89, blue: 0.81))
                    Text(verbatim: storageBytes(value.free))
                        .font(.custom("InstrumentSans-Regular", fixedSize: min(heroNumber, 80)).weight(.semibold))
                        .tracking(-1.5).accessibilityIdentifier("serverSpace")
                } else {
                    Text("Array").font(.raidLabel).foregroundStyle(Color(red: 1, green: 0.89, blue: 0.81))
                    Text(value.state == "STOPPED" ? "Stopped" : "Check array")
                        .font(.raid(36, .semibold, relativeTo: .largeTitle)).tracking(-0.9)
                }
            }
            .padding(.horizontal, 6)
            Button { jump(.storage) } label: { PillLabel(title: "View storage", look: .glass) }
                .accessibilityIdentifier("viewStorage")
        }
        .foregroundStyle(.white)
        .padding(18)
        .padding(.top, 76)
        .frame(maxWidth: .infinity, minHeight: 350, alignment: .bottomLeading)
        .background {
            let shade = Color(red: 20 / 255, green: 9 / 255, blue: 5 / 255)
            ServerArt(motif: .tower).overlay {
                LinearGradient(stops: [.init(color: shade.opacity(0), location: 0.3),
                                       .init(color: shade.opacity(0.9), location: 0.75),
                                       .init(color: shade.opacity(0.94), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .overlay(alignment: .topTrailing) { shortcuts.padding(16) }
        .clipShape(.rect(cornerRadius: 36))
        .shadow(color: Color(red: 0.47, green: 0.16, blue: 0.04).opacity(0.14), radius: 14, y: 7)
    }

    private var shortcuts: some View {
        HStack(spacing: 8) {
            if !viewOnly, let tools = home.tools {
                if tools.offersTerminal { shortcut("terminal", "Terminal", "openTerminal", .terminal(.server)) }
                if tools.offersFiles { shortcut("folder", "Files", "openFiles", .files([])) }
            }
            power
        }
    }

    private func shortcut(_ symbol: String, _ label: LocalizedStringKey, _ id: String, _ page: ToolPage) -> some View {
        Button { openTool(page) } label: { RoundLabel(symbol: symbol, fill: .white, tint: .ink, size: 56) }
            .accessibilityLabel(label).accessibilityIdentifier(id)
    }

    /// Stopping and starting the array. Both ask again on their own sheet.
    @ViewBuilder private var power: some View {
        let options = [ArrayAction.start, .stop].filter { value.arrayTarget.permits($0) }
        let array = value.controlAreas.contains(.array) && !options.isEmpty
        let machine = home.tools?.offersPower == true
        if !viewOnly, array || machine {
            Menu {
                Section(value.name) {
                    if array { ForEach(options, id: \.self) { ActionButton(run: run, action: .array($0, value.arrayTarget)) } }
                    if machine {
                        Button("Restart the server", systemImage: "arrow.clockwise") { openTool(.power(.restart)) }
                        Button("Shut down the server", systemImage: "power", role: .destructive) { openTool(.power(.shutDown)) }
                    }
                }
            } label: { RoundLabel(symbol: "power", fill: .white, tint: .ink, size: 56) }
            .accessibilityLabel("Control \(value.name)").accessibilityIdentifier("serverPowerMenu")
        }
    }

    // MARK: Status

    private var powerProblem: Bool {
        value.power.map { $0.state != .online && $0.state != .unknown } ?? false
    }

    /// The most important first: at most three problems, otherwise an all-clear.
    @ViewBuilder private var problems: some View {
        if let plugin {
            ForEach(plugin.pools.filter { !$0.healthy }, id: \.name) { BrokenPoolCard(pool: $0) }
            ForEach(plugin.forecasts) { item in
                Button { openTool(.history) } label: { ForecastCard(item: item) }
            }
        }
        if powerProblem, let power = value.power {
            NavigationLink(value: ServerPage.power(power.name)) { PowerSummary(power: power).raidCard() }
        }
        let array = !["STARTED", "STOPPED"].contains(value.state)
        let parity = value.parityStatus == "FAILED" || (value.parityErrors ?? 0) > 0
        let drives = value.warnings.prefix(3 - (array ? 1 : 0) - (parity ? 1 : 0))
        VStack(spacing: 10) {
            if array {
                Button { jump(.storage) } label: {
                    row("Check array", Text(verbatim: value.state), "exclamationmark.triangle", .raidDanger, .white)
                }
            }
            if parity {
                Button { jump(.storage) } label: {
                    row("Check parity", Text("View details"), "exclamationmark.triangle", .raidDanger, .white)
                }
            }
            ForEach(drives) { disk in
                NavigationLink(value: ServerPage.drive(disk.id)) { DriveProblem(disk: disk) }
                    .accessibilityIdentifier("warning-" + disk.name)
            }
            if !array, !parity, drives.isEmpty, !layout.hidden.contains(.status), !status.failed {
                if value.state == "STOPPED" {
                    Button { jump(.storage) } label: {
                        row("Array stopped", Text("Shares are not available right now"), "pause.fill", .raidOrange, .ink)
                    }
                } else {
                    row("Everything is fine", Text("Array is running, no disk reports a problem"), "checkmark",
                        .raidSoft, .raidGood, link: false).accessibilityIdentifier("allGood")
                }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ text: Text, _ symbol: String, _ fill: Color, _ tint: Color,
                     link: Bool = true) -> some View {
        StatusRow(title: Text(title), text: text, symbol: symbol, fill: fill, tint: tint, link: link)
    }

    // MARK: Values

    private func pair<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout { content() }.fixedSize(horizontal: false, vertical: true)
    }

    private var usage: some View {
        pair {
            if let cpu = value.cpu {
                let history = run?.cpuHistory ?? []
                let values = Array((history.isEmpty ? [cpu] : history).suffix(12))
                reading("CPU", value.cpuCelsius.map { Text(verbatim: "\(Int($0.rounded())) °C") },
                        "\(Int(cpu.rounded())) %") {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(0..<12, id: \.self) { index in
                            let offset = index - (12 - values.count)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(index == 11 ? Color.raidOrange : .raidTrack)
                                .frame(height: offset < 0 ? 4 : 6 + 30 * min(1, max(0, values[offset] / 100)))
                        }
                    }
                    .frame(height: 36, alignment: .bottom)
                    .accessibilityElement(children: .ignore).accessibilityLabel("CPU history")
                    .accessibilityValue(Text(verbatim: values.map { "\(Int($0.rounded())) %" }.joined(separator: ", ")))
                    .accessibilityIdentifier("serverCPUHistory")
                }
            }
            if let total = value.memoryTotal, let available = value.memoryAvailable, total > 0 {
                let used = total - available
                reading("RAM", Text("of \(DockerStats.bytes(total))"), DockerStats.bytes(used)) {
                    let filled = Int((Double(used) * 10 / Double(total)).rounded())
                    HStack(spacing: 3) {
                        ForEach(0..<10, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 6).fill(index < filled ? Color.raidText : .raidTrack)
                        }
                    }.frame(height: 36).accessibilityHidden(true)
                }
            }
        }
    }

    private func reading<Graphic: View>(_ label: LocalizedStringKey, _ extra: Text?, _ number: String,
                                        @ViewBuilder graphic: () -> Graphic) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(label).font(.raidLabel)
                Spacer(minLength: 0)
                extra?.font(.raidSmall).lineLimit(1).minimumScaleFactor(0.8)
            }.foregroundStyle(Color.raidMuted)
            Text(verbatim: number).font(.raidHeadline).tracking(-0.5).monospacedDigit()
            Spacer(minLength: 6)
            graphic()
        }
        .frame(maxHeight: .infinity)
        .raidCard(padding: 18)
    }

    @ViewBuilder private var counts: some View {
        let containers = value.canReadContainers && value.dockerAvailable
        let machines = value.canReadVMs && value.vmsAvailable
        if containers || machines {
            pair {
                if containers {
                    count(.containers, value.containers).accessibilityIdentifier("liveContainersCount")
                }
                if machines {
                    count(.machines, value.machines).accessibilityIdentifier("liveVMCount")
                }
            }
        }
    }

    private func count(_ area: DashboardArea, _ items: [Overview.Service]) -> some View {
        Button { jump(area) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    IconDisc(symbol: area.symbol, size: 44)
                    Spacer()
                    Chevron()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(area.title).font(.raidTitle)
                    RunningCount(services: items).font(.raidSmall)
                }
            }
            .frame(maxHeight: .infinity)
            .raidCard(padding: 18)
        }
    }

    private var primary: InterfaceReading? {
        let all = value.interfaces?.items?.filter { $0.address != nil } ?? []
        for name in ["br0", "bond0", "eth0"] {
            if let row = all.first(where: { $0.name == name }) { return row }
        }
        return all.first
    }
}

struct StatusRow: View {
    let title: Text
    let text: Text
    let symbol: String
    let fill: Color
    let tint: Color
    var link = true

    var body: some View {
        IconRow(title: title, text: text) {
            IconDisc(symbol: symbol, fill: fill, tint: tint)
        } trailing: {
            if link { Chevron().padding(.trailing, 8) }
        }
        .raidCard(padding: 12, radius: 36)
        .accessibilityElement(children: .combine)
    }
}

struct DriveProblem: View {
    let disk: Overview.Disk

    private var title: Text {
        let name = disk.displayName
        switch disk.problem {
        case .readErrors: return Text("\(name) has read errors")
        case .hot: return Text("\(name) is too hot")
        case .warm: return Text("\(name) is getting warm")
        case .deviceError: return Text("\(name) reports an error")
        case .caution: return Text("\(name) reports a warning")
        case nil: return Text(verbatim: name)
        }
    }

    private var details: Text {
        let line = disk.statusLine
        return line.isEmpty ? Text("View details") : Text(verbatim: line)
    }

    var body: some View {
        StatusRow(title: title, text: details,
                  symbol: disk.problem == .hot || disk.problem == .warm ? "thermometer.medium" : "exclamationmark.triangle",
                  fill: disk.severe ? .raidDanger : .raidOrange, tint: disk.severe ? .white : .ink)
    }
}

/// Until the second measurement there is a placeholder, not an invented zero.
struct NetworkRates: View {
    let row: InterfaceReading
    var body: some View {
        HStack(spacing: 12) {
            Fact(label: Text("Receiving"), value: rate(row.rates?.received))
            Fact(label: Text("Sending"), value: rate(row.rates?.sent))
        }
    }
    private func rate(_ value: Int64?) -> Text {
        Text(verbatim: value.map { DockerStats.bytes($0) + "/s" } ?? "…")
    }
}

struct PowerSummary: View {
    let power: PowerReport

    var body: some View {
        let low = power.state == .low
        let calm = power.state == .online || power.state == .unknown
        VStack(alignment: .leading, spacing: 14) {
            IconRow(Text("UPS"), Text(power.state.label)) {
                IconDisc(symbol: "bolt", fill: calm ? .raidSoft : (low ? .raidDanger : .raidOrange),
                         tint: calm ? .raidText : (low ? .white : .ink))
            }
            if power.charge != nil || power.runtime != nil {
                HStack(spacing: 12) {
                    if let charge = power.charge { Fact(label: Text("Battery"), value: Text(verbatim: "\(charge) %")) }
                    if let runtime = power.runtime {
                        Fact(label: Text("Estimated runtime"),
                             value: Text(verbatim: Duration.seconds(runtime).formatted(
                                .units(allowed: [.hours, .minutes], width: .abbreviated))))
                    }
                }
            }
            if let load = power.load {
                let text = power.watts.map { "\(load) %, \($0.formatted()) W" } ?? "\(load) %"
                Text("Load \(text)").font(.raidSmall).foregroundStyle(Color.raidMuted)
            }
        }
    }
}

/// Progress of a running parity check, or the last result.
struct ParitySummary: View {
    let check: ParityCheck

    private var line: Text {
        if check.status == "RUNNING", let speed = check.bytesPerSecond {
            return Text("Running, \(DockerStats.bytes(speed) + "/s")")
        }
        if !check.active, let date = check.date {
            return parityStatus(check.status) + Text(verbatim: ", " + date.formatted(date: .abbreviated, time: .omitted))
        }
        return parityStatus(check.status)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Parity check").font(.raidSection)
                    line.font(.raid(15)).foregroundStyle(check.status == "FAILED" ? Color.raidBad : .raidMuted)
                        .accessibilityIdentifier("parityPhase")
                    if check.active, let correcting = check.correcting {
                        Text(correcting ? "Check and correct" : "Check only").font(.raidSmall)
                            .foregroundStyle(Color.raidMuted).accessibilityIdentifier("parityMode")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let progress = check.progress {
                    Text(verbatim: "\(progress) %").font(.raidHeadline).monospacedDigit()
                        .accessibilityIdentifier("parityPercent")
                }
            }
            if check.active { Bar(fraction: Double(check.progress ?? 0) / 100) }
            if let errors = check.errors, errors > 0 {
                Text("Errors: \(errors.formatted())").font(.raid(15, .semibold)).foregroundStyle(Color.raidBad)
                    .accessibilityIdentifier("parityErrors")
            }
        }
    }
}

struct Bar: View {
    let fraction: Double
    var height: CGFloat = 12
    var text: String?

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Color.raidTrack)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.raidOrange)
                        .frame(width: max(height, proxy.size.width * min(1, max(0, fraction))))
                }
                .overlay { label(.raidText) }
                .overlay {
                    // Dark again where the text lies on the orange part.
                    label(.ink).accessibilityHidden(true).mask(alignment: .leading) {
                        Rectangle().frame(width: max(height, proxy.size.width * min(1, max(0, fraction))))
                    }
                }
        }
        .frame(height: height)
        .accessibilityHidden(text == nil)
    }

    @ViewBuilder private func label(_ color: Color) -> some View {
        if let text {
            Text(verbatim: text).font(.raid(14, .medium)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(color).padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
