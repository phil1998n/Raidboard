// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Charts
import SwiftUI

extension PluginFunction.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .history: "History"
        case .schedule: "Planned actions"
        case .discovery: "Find the server in the home network"
        case .smart: "SMART values without waking drives"
        case .updates: "Plugin updates"
        case .gpu: "Graphics card"
        case .fans: "Fans"
        case .zfs: "ZFS"
        }
    }
}

private extension PluginFunction.State {
    var title: LocalizedStringKey {
        switch self {
        case .on: "On"
        case .off: "Off"
        case .waiting: "Waiting for the first values"
        case .failing: "Does not work at the moment"
        case .unavailable: "Not available on this server"
        }
    }
}

extension PlannedAction {
    var title: Text {
        switch action {
        case .start: Text("Start \(target)")
        case .stop: Text("Stop \(target)")
        case .restart: Text("Restart \(target)")
        case .reboot: Text("Restart the server")
        case .shutDown: Text("Shut down the server")
        }
    }

    var symbol: String {
        switch action {
        case .start: "play.fill"
        case .stop: "stop.fill"
        case .restart, .reboot: "arrow.clockwise"
        case .shutDown: "power"
        }
    }

    static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// The next moment this would run, nil if there is none.
    func upcoming(after now: Date, in zone: TimeZone) -> Date? {
        let calendar = Self.calendar(zone)
        if days.isEmpty {
            guard let date, let moment = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date) else { return nil }
            return moment > now ? moment : nil
        }
        return days.compactMap { day in
            calendar.nextDate(after: now, matching: DateComponents(hour: minute / 60, minute: minute % 60, weekday: day % 7 + 1),
                              matchingPolicy: .nextTime)
        }.min()
    }

    func possible(now: Date, in zone: TimeZone) -> Bool {
        guard action.concernsServer || !target.isEmpty, let next = upcoming(after: now, in: zone) else { return false }
        // A weekly plan simply starts with the following date.
        return !days.isEmpty || next.timeIntervalSince(now) >= Double(action.leadMinutes * 60)
    }

    func rhythm(in zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: .app)
        style.timeZone = zone
        let calendar = Self.calendar(zone)
        let time = (calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date ?? .now) ?? .now).formatted(style)
        if days.isEmpty {
            var day = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: .app)
            day.timeZone = zone
            return String(localized: "Once: \(date?.formatted(day) ?? "–"), \(time)")
        }
        if days.count == 7 { return String(localized: "Every day, \(time)") }
        var week = Calendar.current
        week.locale = .app
        let names = week.shortWeekdaySymbols
        return days.sorted().map { names[$0 % 7] }.joined(separator: ", ") + ", " + time
    }
}

enum ServerMoment {
    static func text(_ date: Date, _ zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: PlannedAction.calendar(zone).isDateInToday(date) ? .omitted : .abbreviated, time: .shortened, locale: .app)
        style.timeZone = zone
        return date.formatted(style)
    }
}

/// Plugin, history and planned actions. Opens with any of the three.
struct PluginPages: View {
    let model: any PluginModel
    let start: ToolPage
    let server: String
    let containers: [Overview.Service]
    @Environment(\.dismiss) private var dismiss

    private var signingIn: Bool { model.signIn.map { $0.stage != .open } ?? false }

    var body: some View {
        NavigationStack {
            page(start)
                .toolbar { ToolClose { dismiss() } }
                .navigationDestination(for: ToolPage.self) { page($0) }
        }
        .sheet(isPresented: .constant(signingIn)) {
            if let access = model.signIn {
                NavigationStack {
                    SSHSteps(model: access, server: server, leave: { access.close() })
                        .navigationTitle("Change the plugin").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolClose { access.close() } }
                }
                .foregroundStyle(Color.raidText).interactiveDismissDisabled().coveredWhenInactive()
            }
        }
    }

    @ViewBuilder private func page(_ page: ToolPage) -> some View {
        switch page {
        case .history: PluginHistoryPage(model: model)
        case .plans: PlansPage(model: model, containers: containers)
        default: PluginMainPage(model: model)
        }
    }
}

private struct PluginFrame<Content: View>: View {
    let title: LocalizedStringKey
    let model: any PluginModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Gutter.gap) {
                if let problem = model.problem {
                    HStack(spacing: 14) {
                        IconDisc(symbol: "exclamationmark.triangle", fill: .raidOrange, tint: .ink)
                        Text(verbatim: problem).font(.raidBody).accessibilityIdentifier("pluginProblem")
                    }.raidCard()
                }
                content()
            }
            .buttonStyle(.raid)
            .padding(.horizontal, Gutter.page).padding(.vertical, 12)
        }
        .overlay(alignment: .bottom) {
            if model.busy {
                HStack(spacing: 10) { ProgressView().controlSize(.small).tint(.raidOrange); Text("Working…") }
                    .font(.raidLabel).foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Color.raidNavigation, in: Capsule()).padding(.bottom, 16)
            }
        }
        .background(Color.raidBackground)
        .refreshable { model.reload() }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

private struct PluginMainPage: View {
    let model: any PluginModel
    @AppStorage("server.viewOnly") private var viewOnly = false

    var body: some View {
        PluginFrame(title: "Raidboard plugin", model: model) {
            switch model.state {
            case .loading: ProgressView().controlSize(.large).tint(.raidOrange).frame(maxWidth: .infinity).padding(.vertical, 60)
            case .missing:
                MessageCard(symbol: "puzzlepiece.extension", title: "Not installed", text: Text("Raidboard works without it. With the free plugin on your server you also get history over weeks, planned actions, SMART values without waking drives, and values for graphics card, fans and ZFS."))
                Link(destination: URL(string: "https://github.com/phil1998n/Raidboard_plugin")!) {
                    PillLabel(title: "Open the project page", symbol: "arrow.up.right")
                }
            case .unreadable: retry("The plugin is installed, but its values cannot be read. After a restart of the server it can take five minutes until they are there.")
            case .failed: retry("The server did not answer.")
            case .appTooOld:
                MessageCard(symbol: "puzzlepiece.extension", text: Text("The plugin on the server is newer than this app. Please update Raidboard."))
            case .ready(let page): ready(page)
            }
        }
    }

    @ViewBuilder private func retry(_ text: LocalizedStringKey) -> some View {
        MessageCard(symbol: "puzzlepiece.extension", text: Text(text))
        Button { model.reload() } label: { PillLabel(title: "Try again", symbol: "arrow.clockwise") }
    }

    @ViewBuilder private func ready(_ page: PluginPage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            IconRow(title: Text(page.stale ? "Plugin is not answering" : "Plugin is running"),
                    text: Text("Version \(page.version), last run: \(Moment.text(page.lastRun))")) {
                IconDisc(symbol: page.stale ? "exclamationmark.triangle" : "puzzlepiece.extension",
                         tint: page.stale ? .raidBad : .raidGood)
            } trailing: { EmptyView() }
            if page.stale {
                Text("The values are too old. Usually they are renewed every five minutes. A look at Settings, Raidboard in Unraid may help.")
                    .font(.raidSmall).foregroundStyle(Color.raidBad)
            }
        }.raidCard().accessibilityIdentifier("pluginState")
        VStack(alignment: .leading, spacing: 18) {
            if page.works(.history) {
                NavigationLink(value: ToolPage.history) {
                    IconRow(Text("History"), Text("Usage, temperatures and space over up to eight weeks")) { IconDisc(symbol: "chart.xyaxis.line") }
                }.accessibilityIdentifier("pluginHistory")
            }
            if page.works(.schedule) {
                NavigationLink(value: ToolPage.plans) {
                    IconRow(Text("Planned actions"), plans(page)) { IconDisc(symbol: "calendar") }
                }.accessibilityIdentifier("pluginPlans")
            }
            IconRow(title: Text("Plugin updates"), text: updates(page)) { IconDisc(symbol: "arrow.clockwise") } trailing: { EmptyView() }
            ForEach(page.updates.filter { $0.available != nil }, id: \.name) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.name).font(.raidLabel)
                    Text("\(item.installed), available: \(item.available ?? "")").font(.raidSmall).foregroundStyle(Color.raidMuted)
                }
            }
        }.raidCard()
        if HardwareCard.shows(page) { HardwareCard(page: page) }
        SectionTitle("Functions").padding(.top, 8)
        VStack(alignment: .leading, spacing: 18) {
            ForEach(page.functions) { item in
                let words = VStack(alignment: .leading, spacing: 2) {
                    Text(item.kind.title).font(.raidTitle)
                    Text(item.state.title).font(.raidSmall).foregroundStyle(Color.raidMuted)
                }
                if item.kind.switchable, item.state != .unavailable, !viewOnly {
                    Toggle(isOn: Binding(get: { item.state != .off }, set: { model.set(item.kind, on: $0) })) { words }
                        .tint(.raidOrange).disabled(model.busy).accessibilityIdentifier("function-" + item.kind.rawValue)
                } else { words.accessibilityElement(children: .combine) }
            }
            Text("Changes need the root password. A switched-on function gets new values every five minutes.")
                .font(.raidSmall).foregroundStyle(Color.raidMuted)
        }.raidCard()
    }

    private func plans(_ page: PluginPage) -> Text {
        guard let next = NextPlanCard.next(page), let date = next.next else {
            return Text("Start or stop containers, restart or shut down the server on schedule")
        }
        return Text("Next: \(next.title), \(ServerMoment.text(date, page.zone))")
    }

    private func updates(_ page: PluginPage) -> Text {
        let count = page.updates.filter { $0.available != nil }.count
        guard let checked = page.updatesChecked else { return Text("Unraid has not looked for updates since the last start.") }
        if count == 0 { return Text("Everything is up to date. Last checked: \(Moment.text(checked))") }
        return count == 1 ? Text("1 update available") : Text("\(count) updates available")
    }
}

// MARK: Overview

struct HardwareCard: View {
    let page: PluginPage
    @Environment(\.dynamicTypeSize) private var size

    static func shows(_ page: PluginPage) -> Bool {
        !page.graphics.isEmpty || !page.fans.isEmpty || page.pools.contains(where: \.healthy)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(page.graphics, id: \.name) { graphics($0) }
            if !page.fans.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    plain(Text("Fans"), nil, "fan")
                    ForEach(page.fans, id: \.name) { fan in
                        HStack {
                            Text(verbatim: fan.name).font(.raidBody)
                            Spacer()
                            (fan.rpm == 0 ? Text("Not turning") : Text("\(fan.rpm) rpm")).font(.raidLabel).monospacedDigit()
                                .foregroundStyle(fan.rpm == 0 ? Color.raidWarning : .raidText)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }
            let pools = page.pools.filter(\.healthy)
            if !pools.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    plain(Text("ZFS"), cache, "internaldrive")
                    ForEach(pools, id: \.name) { PoolRow(pool: $0) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .raidCard().accessibilityIdentifier("hardwareCard")
    }

    private var cache: Text? {
        page.cacheBytes.map { size in
            page.cacheHitPercent.map { Text("Cache in RAM: \(storageBytes(size)), \(DockerStats.percent($0).replacing(" ", with: "\u{a0}")) hits") }
                ?? Text("Cache in RAM: \(storageBytes(size))")
        }
    }

    private func plain(_ title: Text, _ text: Text?, _ symbol: String) -> some View {
        IconRow(title: title, text: text) { IconDisc(symbol: symbol) } trailing: { EmptyView() }
    }

    @ViewBuilder private func graphics(_ card: PluginPage.Graphics) -> some View {
        let details = [card.celsius.map { "\(Int($0.rounded())) °C" }, card.watts.map { "\(Int($0.rounded())) W" },
                       card.fanPercent.map { String(localized: "fan \("\($0) %")") }].compactMap(\.self).joined(separator: ", ")
        VStack(alignment: .leading, spacing: 12) {
            plain(Text(verbatim: card.name), card.asleep ? Text("Asleep") : (details.isEmpty ? nil : Text(verbatim: details)), "cpu")
            if !card.asleep {
                let row = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                row {
                    if let load = card.load { Fact(label: Text("Load"), value: Text(verbatim: "\(Int(load.rounded())) %")) }
                    if let used = card.memoryUsed {
                        Fact(label: Text("Memory"), value: card.memoryTotal.map { Text("\(storageBytes(used)) of \(storageBytes($0))") }
                             ?? Text(verbatim: storageBytes(used)))
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
            }
        }
    }
}

private struct PoolRow: View {
    let pool: PluginPage.Pool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: pool.name)
                Spacer()
                if pool.healthy { Text("OK") } else { Text(verbatim: pool.state) }
            }.font(.raidLabel)
            if let used = pool.used, let size = pool.size, size > 0 {
                ProgressView(value: min(1, max(0, Double(used) / Double(size)))).tint(.raidOrange)
                Text("\(storageBytes(used)) of \(storageBytes(size))").font(.raidSmall).foregroundStyle(Color.raidMuted)
            }
            if let percent = pool.scanPercent {
                Text("Check is running: \(DockerStats.percent(percent))").font(.raidSmall).foregroundStyle(Color.raidMuted)
            } else if let last = pool.lastScan {
                let errors = pool.scanErrors ?? 0, date = last.formatted(date: .abbreviated, time: .omitted)
                (errors == 0 ? Text("Last check: \(date), no errors") : Text("Last check: \(date), errors: \(errors)"))
                    .font(.raidSmall).foregroundStyle(errors == 0 ? Color.raidMuted : .raidBad)
            }
        }.accessibilityElement(children: .combine)
    }
}

/// Always at the top of the overview, whatever is hidden.
struct BrokenPoolCard: View {
    let pool: PluginPage.Pool

    private var reason: Text {
        if pool.dataErrors { return Text("Files are damaged. Details are in Unraid.") }
        if pool.faultyDevices == 1 { return Text("1 device is missing or faulty.") }
        if pool.faultyDevices > 1 { return Text("\(pool.faultyDevices) devices are missing or faulty.") }
        return pool.deviceErrors ? Text("A device reports errors. The data is still fine.") : Text(verbatim: pool.state)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            IconRow(title: Text("ZFS pool \(pool.name) has a problem"), text: reason, textTint: .raidBad) {
                IconDisc(symbol: "exclamationmark.triangle", fill: .raidDanger, tint: .white)
            } trailing: { EmptyView() }
            PoolRow(pool: pool)
        }.raidCard().accessibilityIdentifier("brokenPool")
    }
}

struct ForecastCard: View {
    let item: StorageForecast

    var body: some View {
        let percent = (item.usedPercent / 100).formatted(.percent.precision(.fractionLength(0)))
        IconRow(title: Text(verbatim: item.title), text: Text("Median daily usage is \(percent)")) {
            IconDisc(symbol: "chart.line.uptrend.xyaxis", fill: item.urgent ? .raidDanger : .raidOrange, tint: item.urgent ? .white : .ink)
        } trailing: { Chevron() }
        .raidCard().accessibilityIdentifier("forecast-" + item.id)
    }
}

struct NextPlanCard: View {
    let page: PluginPage

    static func next(_ page: PluginPage) -> PlannedAction? {
        page.plans.filter { $0.enabled && !$0.skipped && $0.next != nil }.min { ($0.next ?? .distantFuture) < ($1.next ?? .distantFuture) }
    }

    var body: some View {
        if let plan = Self.next(page), let date = plan.next {
            IconRow(plan.title, Text(verbatim: ServerMoment.text(date, page.zone))) { IconDisc(symbol: "calendar") }
                .raidCard()
        }
    }
}

// MARK: History

private struct PluginHistoryPage: View {
    let model: any PluginModel
    @State private var period = HistoryPeriod.day

    var body: some View {
        PluginFrame(title: "History", model: model) {
            Tabs(items: [.init(value: .day, title: "Day", id: "historyDay"), .init(value: .week, title: "Week", id: "historyWeek"),
                         .init(value: .weeks, title: "8 weeks", id: "historyWeeks")], selection: $period)
            if let history = model.histories[period] {
                let shown = HistoryMeasure.allCases.filter { !$0.names(in: history).isEmpty }
                if shown.isEmpty {
                    MessageCard(symbol: "chart.xyaxis.line", text: Text("There are no values for this period yet. The plugin records them from now on."))
                }
                ForEach(shown, id: \.self) { MeasureCard(measure: $0, names: $0.names(in: history), history: history, period: period).id($0.rawValue + "\(period)") }
            } else if model.problem == nil {
                ProgressView().controlSize(.large).tint(.raidOrange).frame(maxWidth: .infinity).padding(.vertical, 60)
            } else {
                Button { model.load(period) } label: { PillLabel(title: "Try again", symbol: "arrow.clockwise") }
            }
        }
        .task(id: period) { if model.histories[period] == nil { model.load(period) } }
    }
}

/// A series is named like the key, or starts with it when there are several.
enum HistoryMeasure: String, CaseIterable {
    case cpu = "cpu", memory = "ram", cpuHeat = "cpuTemp", driveHeat = "temp:", used = "use:", graphics = "gpuLoad:", graphicsHeat = "gpuTemp:"

    var title: LocalizedStringKey {
        switch self {
        case .cpu: "CPU"
        case .memory: "RAM"
        case .cpuHeat: "CPU temperature"
        case .driveHeat: "Drive temperature"
        case .used: "Used space"
        case .graphics: "Graphics card"
        case .graphicsHeat: "Graphics card temperature"
        }
    }
    var percent: Bool { [.cpu, .memory, .used, .graphics].contains(self) }

    func names(in history: PluginHistory) -> [String] {
        history.series.filter { name, values in
            (rawValue.hasSuffix(":") ? name.hasPrefix(rawValue) : name == rawValue) && values.contains { $0 != nil }
        }.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func text(_ value: Double) -> String { "\(Int(value.rounded())) " + (percent ? "%" : "°C") }

    func label(_ name: String) -> String {
        let short = String(name.dropFirst(rawValue.count))
        if self == .used, short == "array" { return String(localized: "Array") }
        if self == .graphics || self == .graphicsHeat, let number = Int(short) { return String(localized: "Card \(number + 1)") }
        return short
    }
}

private struct MeasureCard: View {
    let measure: HistoryMeasure
    let names: [String]
    let history: PluginHistory
    let period: HistoryPeriod
    @State private var chosen: String?
    @State private var picked: Date?
    @Environment(\.dynamicTypeSize) private var size

    private func facts<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        (size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8)))
            .callAsFunction(content)
    }

    private struct Sample: Identifiable { let id, segment: Int; let date: Date; let value: Double }

    private func date(_ index: Int) -> Date { Date(timeIntervalSince1970: Double(history.start + Int64(index) * history.step)) }

    var body: some View {
        let name = chosen.flatMap { names.contains($0) ? $0 : nil } ?? names[0]
        let values = history.series[name] ?? []
        let samples = samples(values)
        let index = picked.map { min(values.count - 1, max(0, Int((($0.timeIntervalSince1970 - Double(history.start)) / Double(history.step)).rounded()))) }
            ?? samples.last?.id ?? 0
        let known = samples.map(\.value)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(measure.title).font(.raidLabel).frame(maxWidth: .infinity, alignment: .leading)
                Text(date(index).formatted((period == .day ? Date.FormatStyle.dateTime.hour().minute() : .dateTime.month(.abbreviated).day().hour().minute()).locale(.app)))
                    .font(.raidSmall)
            }.foregroundStyle(Color.raidMuted)
            (values[index].map { Text(verbatim: measure.text($0)) } ?? Text("Not measured")).font(.raidHeadline).monospacedDigit()
            if names.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(names, id: \.self) { item in
                            Button { chosen = item; picked = nil } label: {
                                Text(verbatim: measure.label(item)).font(.raidSmall)
                                    .foregroundStyle(item == name ? Color.raidOnAction : .raidText)
                                    .padding(.horizontal, 14).frame(minHeight: 44)
                                    .background(item == name ? Color.raidText : .raidSoft, in: Capsule())
                            }.accessibilityAddTraits(item == name ? .isSelected : [])
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            chart(samples, count: values.count)
            facts {
                Fact(label: Text("Lowest"), value: Text(verbatim: measure.text(known.min() ?? 0)))
                Fact(label: Text("Average"), value: Text(verbatim: measure.text(known.reduce(0, +) / Double(max(1, known.count)))))
                Fact(label: Text("Highest"), value: Text(verbatim: measure.text(known.max() ?? 0)))
            }
        }
        .raidCard().accessibilityElement(children: .contain).accessibilityIdentifier("measure-" + measure.rawValue)
    }

    /// A gap means: not measured. The line must not bridge it.
    private func samples(_ values: [Double?]) -> [Sample] {
        var segment = 0
        return values.enumerated().compactMap { index, value in
            guard let value else { segment += 1; return nil }
            return Sample(id: index, segment: segment, date: date(index), value: value)
        }
    }

    private func chart(_ samples: [Sample], count: Int) -> some View {
        let low = samples.map(\.value).min() ?? 0, high = samples.map(\.value).max() ?? 1
        return Chart {
            ForEach(samples) { point in
                LineMark(x: .value("Date", point.date), y: .value("Value", point.value), series: .value("Segment", point.segment))
                    .foregroundStyle(Color.raidOrange).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let picked { RuleMark(x: .value("Date", picked)).foregroundStyle(Color.raidMuted) }
        }
        .chartXScale(domain: date(0)...date(max(1, count - 1)))
        .chartYScale(domain: measure.percent ? 0...100 : (low - 3).rounded(.down)...(high + 3).rounded(.up))
        .chartXSelection(value: $picked)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Color.raidTrack.opacity(0.6))
                AxisValueLabel(format: period == .day ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day())
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Color.raidTrack.opacity(0.6))
                AxisValueLabel()
            }
        }
        .frame(height: 160)
        .accessibilityLabel(measure.title)
    }
}

// MARK: Plans

private struct PlansPage: View {
    let model: any PluginModel
    let containers: [Overview.Service]
    @AppStorage("server.viewOnly") private var viewOnly = false
    @State private var editing: PlannedAction?
    @State private var removing: PlannedAction?

    private var page: PluginPage? { if case .ready(let page) = model.state { page } else { nil } }

    var body: some View {
        PluginFrame(title: "Planned actions", model: model) {
            if let page, page.works(.schedule) {
                Text("The plugin runs these actions, even when the iPhone is off. It announces a restart or shutdown in Unraid ten minutes ahead, so there is time to cancel.")
                    .font(.raidSmall).foregroundStyle(Color.raidMuted)
                if page.plans.isEmpty { MessageCard(symbol: "calendar", text: Text("Nothing is planned yet.")) }
                ForEach(page.plans) { card($0, page.zone) }
                if viewOnly {
                    Text("View only is on. You can turn it off in the settings.").font(.raidSmall).foregroundStyle(Color.raidMuted)
                } else if page.plans.count < PlannedAction.limit {
                    Button { editing = PlannedAction() } label: { PillLabel(title: "Plan an action", symbol: "plus") }
                        .disabled(model.busy).accessibilityIdentifier("addPlan")
                }
                Text("All times are in the time zone of the server, \(page.zone.identifier).").font(.raidSmall).foregroundStyle(Color.raidMuted)
            } else if model.state == .loading {
                ProgressView().controlSize(.large).tint(.raidOrange).frame(maxWidth: .infinity).padding(.vertical, 60)
            } else {
                MessageCard(symbol: "calendar", text: Text("Planned actions are not available at the moment. You can switch them on in the plugin."))
            }
        }
        .sheet(item: $editing) { plan in
            PlanEditor(plan: plan, zone: page?.zone ?? .current, containers: containers.map(\.name)) { model.save($0) }
        }
        .confirmationDialog("Remove this action?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { plan in
            Button("Remove", role: .destructive) { model.remove(plan) }
        }
    }

    private func card(_ plan: PlannedAction, _ zone: TimeZone) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconRow(title: plan.title, text: Text(verbatim: plan.rhythm(in: zone))) { IconDisc(symbol: plan.symbol) } trailing: { EmptyView() }
                if !viewOnly {
                    Toggle(isOn: Binding(get: { plan.enabled }, set: { model.enable(plan, $0) })) { plan.title }
                        .labelsHidden().tint(.raidOrange)
                        .disabled(model.busy || (!plan.enabled && !plan.possible(now: .now, in: zone)))
                }
            }
            if plan.enabled, let next = plan.next {
                (plan.skipped ? Text("Left out: \(ServerMoment.text(next, zone))") : Text("Next time: \(ServerMoment.text(next, zone))"))
                    .font(.raidSmall).foregroundStyle(plan.skipped ? Color.raidWarning : .raidMuted)
            }
            if let last = plan.lastRun, let result = plan.lastResult {
                let date = ServerMoment.text(last, zone)
                Group {
                    switch result {
                    case .done: Text("Last carried out: \(date).")
                    case .skipped: Text("Left out: \(date)")
                    case .failed: Text("Failed: \(date).").foregroundStyle(Color.raidBad)
                    }
                }.font(.raidSmall).foregroundStyle(Color.raidMuted)
            }
            if !viewOnly {
                HStack(spacing: 8) {
                    Button { editing = plan } label: { SoftLabel(title: "Change", symbol: "pencil") }
                    Menu {
                        if plan.enabled, plan.next != nil, !plan.days.isEmpty {
                            Button(plan.skipped ? "Do not leave it out" : "Leave out the next time", systemImage: "forward.end") { model.skip(plan, !plan.skipped) }
                        }
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = plan }
                    } label: { RoundLabel(symbol: "ellipsis", fill: .raidSoft, size: 48) }
                    .accessibilityLabel("More actions")
                }.disabled(model.busy)
            }
        }.raidCard().accessibilityElement(children: .contain).accessibilityIdentifier("plan-" + plan.id)
    }
}

private struct PlanEditor: View {
    @State var plan: PlannedAction
    let zone: TimeZone
    let containers: [String]
    let save: (PlannedAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var moment = Date()
    @State private var weekly = true
    @State private var week: Set<Int> = Set(1...7)

    private var calendar: Calendar { PlannedAction.calendar(zone) }
    private var result: PlannedAction {
        var copy = plan
        let time = calendar.dateComponents([.hour, .minute], from: moment)
        copy.minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        copy.days = weekly ? week : []
        copy.date = weekly ? nil : calendar.startOfDay(for: moment)
        if copy.action.concernsServer { copy.target = "" }
        copy.enabled = true
        return copy
    }

    var body: some View {
        let possible = result.possible(now: .now, in: zone)
        NavigationStack {
            Form {
                Section {
                    Picker("Action", selection: $plan.action) {
                        Text("Start container").tag(PlannedAction.Action.start)
                        Text("Stop container").tag(PlannedAction.Action.stop)
                        Text("Restart container").tag(PlannedAction.Action.restart)
                        Text("Restart the server").tag(PlannedAction.Action.reboot)
                        Text("Shut down the server").tag(PlannedAction.Action.shutDown)
                    }.accessibilityIdentifier("planAction")
                    if !plan.action.concernsServer {
                        if containers.isEmpty { Text("There are no containers on this server.") }
                        else {
                            Picker("Container", selection: $plan.target) {
                                if !containers.contains(plan.target) { (plan.target.isEmpty ? Text("Choose") : Text(verbatim: plan.target)).tag(plan.target) }
                                ForEach(containers, id: \.self) { Text(verbatim: $0).tag($0) }
                            }.accessibilityIdentifier("planTarget")
                        }
                    }
                } footer: {
                    if plan.action.concernsServer {
                        Text("This stops the array and all containers. If a parity check or the mover is running, it is left out. After shutting down, the server has to be switched on again.")
                    }
                }
                Section {
                    Picker("Repeat", selection: $weekly) {
                        Text("Every week").tag(true)
                        Text("Once").tag(false)
                    }.pickerStyle(.segmented)
                    if weekly { days }
                    DatePicker(weekly ? "Time" : "Date and time", selection: $moment,
                               displayedComponents: weekly ? .hourAndMinute : [.date, .hourAndMinute])
                } footer: {
                    Text(plan.action.concernsServer ? "Restarting and shutting down need at least fifteen minutes of lead time."
                         : "It needs at least five minutes of lead time.")
                }
            }
            .raidList()
            .navigationTitle("Action").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(result); dismiss() }.disabled(!possible).accessibilityIdentifier("savePlan")
                }
            }
        }
        .environment(\.timeZone, zone).environment(\.calendar, calendar)
        .coveredWhenInactive()
        .onAppear {
            weekly = !plan.days.isEmpty
            if weekly { week = plan.days }
            // A date that is over cannot be chosen again. Start with tomorrow.
            let tomorrow = Date().addingTimeInterval(86_400)
            let day = plan.date.map { max($0, calendar.startOfDay(for: .now)) } ?? tomorrow
            moment = calendar.date(bySettingHour: plan.minute / 60, minute: plan.minute % 60, second: 0, of: day) ?? tomorrow
        }
    }

    private var days: some View {
        let names = Calendar.current.veryShortWeekdaySymbols, full = Calendar.current.weekdaySymbols
        return HStack(spacing: 4) {
            ForEach(1...7, id: \.self) { day in
                let on = week.contains(day)
                Button { if on { if week.count > 1 { week.remove(day) } } else { week.insert(day) } } label: {
                    Text(verbatim: names[day % 7]).font(.raidLabel).minimumScaleFactor(0.6)
                        .foregroundStyle(on ? Color.raidOnAction : .raidText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(on ? Color.raidText : .raidSoft, in: Capsule())
                }
                .buttonStyle(.raid)
                .accessibilityLabel(Text(verbatim: full[day % 7])).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

// MARK: Wake

struct WakeCard: View {
    let model: any WakeModel
    let server: String

    var body: some View {
        if model.state != .unavailable {
            VStack(alignment: .leading, spacing: 18) {
                IconRow(title: Text(model.state == .waiting ? "Wake signal sent" : "Server turned off?"), text: text) {
                    IconDisc(symbol: "power", fill: .raidOrange, tint: .ink)
                } trailing: {
                    if [.sending, .waiting].contains(model.state) { ProgressView().tint(.raidOrange) }
                }
                if ![.sending, .waiting].contains(model.state) {
                    Button { model.wake() } label: { PillLabel(title: "Turn on \(server)", symbol: "power") }
                        .buttonStyle(.raid).accessibilityIdentifier("wakeServer")
                }
            }.raidCard().accessibilityElement(children: .contain).accessibilityIdentifier("wakeCard")
        }
    }

    private var text: Text {
        switch model.state {
        case .waiting: Text("Starting usually takes a few minutes. The server appears here as soon as it answers.")
        case .noHomeNetwork: Text("Your iPhone is not on Wi-Fi. The wake signal only works in your home network, not over VPN or mobile data.")
        case .noAnswer: Text("\(server) did not answer. Wake-on-LAN must be enabled in the BIOS and on the network card, and the iPhone must be in the same network.")
        default: Text("Raidboard can wake it over your home network (Wake-on-LAN).")
        }
    }
}
