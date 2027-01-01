// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct LiveManagement: View {
    let home: ServerHome
    let run: ServerUpdates?
    let value: Overview
    let endpoint: ServerEndpoint
    @AppStorage("server.viewOnly") private var viewOnly = false
    @Environment(\.openTool) private var openTool

    var body: some View {
        LivePage(title: Text("Manage"), subtitle: Text("Everything on \(value.name)")) {
            Group {
                card("Server") {
                    link(.shares, "Shares", "Free space and settings", "folder", "serverShares")
                    if value.canReadNetwork {
                        link(.network, "Network", "Addresses and transfer rates", "network", "serverInterfaces")
                    }
                    if let power = value.power {
                        link(.power(power.name), "UPS", "Battery and load", "bolt", "serverPower")
                    }
                    link(.alerts, "Alerts", "Messages from Unraid", "bell", "manageAlerts")
                    if !viewOnly, let tools = home.tools {
                        if tools.offersFiles {
                            tool(.files([]), "Files", "Browse shares, copy, move, delete", "doc.on.doc", "manageFiles")
                        }
                        if tools.offersTerminal {
                            tool(.terminal(.server), "Terminal", "Command line over SSH", "terminal", "manageTerminal")
                        }
                    }
                }
                if let plugin = home.tools?.plugin {
                    card("Raidboard plugin") {
                        tool(.plugin, "Status and functions", "Optional add-on for Unraid with more functions", "puzzlepiece.extension", "managePlugin")
                        if case .ready(let page) = plugin.state {
                            if page.works(.history) {
                                tool(.history, "History", "Usage, temperatures and space over up to eight weeks", "chart.xyaxis.line", "manageHistory")
                            }
                            if page.works(.schedule) {
                                tool(.plans, "Planned actions", "Start or stop containers, restart or shut down the server on schedule", "calendar", "managePlans")
                            }
                        }
                    }
                }
                if viewOnly {
                    Text("View only is on. Administration pages are hidden.")
                        .font(.raidSmall).foregroundStyle(Color.raidMuted)
                } else {
                    administration
                }
                card("Security") {
                    Toggle(isOn: $viewOnly) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("View only").font(.raidTitle)
                            Text("Hides every button that changes the server").font(.raidSmall).foregroundStyle(Color.raidMuted)
                        }
                    }.tint(.raidOrange).accessibilityIdentifier("viewOnly")
                }
                card("About this server") {
                    Detail("Name", value.name)
                    Detail("Unraid", value.unraid)
                    if let api = value.api { Detail("API", api) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Address").font(.raidSmall).foregroundStyle(Color.raidMuted)
                        Text(verbatim: String(endpoint.url.absoluteString.dropLast("/graphql".count)))
                            .font(.raid(15, .semibold, relativeTo: .subheadline))
                            .accessibilityIdentifier("serverTarget")
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// The first two groups stand here like on Android. Settings and tools
    /// have their own page, so this list stays short.
    @ViewBuilder private var administration: some View {
        let groups = AdminPage.groups
        ForEach(groups.prefix(2).indices, id: \.self) { index in
            card(index == 0 ? "System" : "Apps and extensions") {
                ForEach(groups[index].1) { page in AdminButton(home: home, page: page, style: .row) }
                if index == 0 {
                    AdminPagesButton(home: home)
                }
            }
        }
        Text("These pages open your server’s protected Unraid interface. Face ID or your passcode is required.")
            .font(.raidSmall).foregroundStyle(Color.raidMuted)
    }

    private func card<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title).padding(.top, 8)
            VStack(alignment: .leading, spacing: 18) { content() }.raidCard()
        }
    }

    private func tool(_ page: ToolPage, _ title: LocalizedStringKey, _ text: LocalizedStringKey,
                      _ symbol: String, _ id: String) -> some View {
        Button { openTool(page) } label: { IconRow(Text(title), Text(text)) { IconDisc(symbol: symbol) } }
            .accessibilityIdentifier(id)
    }

    private func link(_ page: ServerPage, _ title: LocalizedStringKey, _ text: LocalizedStringKey,
                      _ symbol: String, _ id: String) -> some View {
        NavigationLink(value: page) {
            IconRow(Text(title), Text(text)) { IconDisc(symbol: symbol) }
        }.accessibilityIdentifier(id)
    }
}

/// Pages below the tabs of a connected server.
struct LiveDestination: View {
    let home: ServerHome
    let run: ServerUpdates?
    let page: ServerPage
    let navigation: ServerNavigation
    let openUsage: ((Overview.Service) -> Void)?
    let openLogs: ((Overview.Service) -> Void)?

    var body: some View {
        if let value = navigation.value, page.available(in: value) {
            switch page {
            case .container(let id):
                if let item = value.containers.first(where: { $0.id == id }) {
                    LiveContainerPage(home: home, run: run, item: item, value: value, openUsage: openUsage, openLogs: openLogs)
                }
            case .machine(let id):
                if let vm = value.machines.first(where: { $0.id == id }) {
                    Subpage(title: vm.name) {
                        MachineCard(home: home, run: run, value: value, vm: vm, link: false)
                        AccessHint(home: home, value: value, area: .vms)
                    }
                }
            case .drive(let id):
                if let disk = value.drive(id) { LiveDrive(disk: disk) }
            case .network:
                LiveNetwork(section: value.interfaces)
            case .power:
                if let power = value.power {
                    Subpage(title: String(localized: "UPS")) { PowerSummary(power: power).raidCard() }
                }
            case .shares:
                Subpage(title: String(localized: "Shares")) { ShareCard(shares: value.shares) }
            case .share(let id):
                if let share = value.shares.items?.first(where: { $0.id == id }) { LiveShare(home: home, share: share) }
            case .alerts:
                LiveAlerts(home: home, run: run, value: value)
            case .notice(let id, let archived):
                if let notice = value.notice(id, archived: archived) {
                    Subpage(title: notice.title) { NoticeCard(item: notice, run: nil, whole: true) }
                }
            case .tabs: EmptyView()
            }
        }
    }
}

/// A page with the native back button and the same background and spacing.
struct Subpage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @Environment(\.liveStatus) private var status

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Gutter.gap) {
                if let since = status.updatingSince {
                    Text("Updating, as of \(Moment.text(since))").font(.raidSmall).foregroundStyle(Color.raidMuted)
                }
                if status.failed { StaleNote() }
                content()
            }
            .padding(.horizontal, Gutter.page).padding(.top, 8).padding(.bottom, 20)
        }
        .background(Color.raidBackground)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .refreshable { await status.refresh() }
        .aboveNavigation()
    }
}

private struct LiveDrive: View {
    let disk: Overview.Disk

    var body: some View {
        HeroPage(title: disk.displayName, fill: Color(red: 20 / 255, green: 9 / 255, blue: 5 / 255)) {
            Image(systemName: "internaldrive").font(.system(size: 76, weight: .light))
                .foregroundStyle(Color.raidOrange).padding(.top, 36).accessibilityHidden(true)
        } content: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: disk.displayName).font(.raidScreen).tracking(-0.7).accessibilityAddTraits(.isHeader)
                    Text(verbatim: storageBytes(disk.capacity)).font(.raidBody).foregroundStyle(Color.raidMuted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if disk.sleeping || disk.celsius != nil {
                    let hot = disk.problem == .hot && !disk.sleeping, warm = disk.problem == .warm && !disk.sleeping
                    HStack(spacing: 5) {
                        Image(systemName: disk.sleeping ? "moon" : "thermometer.medium").accessibilityHidden(true)
                        disk.temperatureText
                    }
                    .font(.raidTitle)
                    .foregroundStyle(hot ? Color.white : (warm ? .ink : .raidText))
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(hot ? Color.raidDanger : (warm ? .raidOrange : .raidCard), in: Capsule())
                    .accessibilityElement(children: .ignore).accessibilityLabel("Temperature")
                    .accessibilityValue(disk.temperatureText).accessibilityIdentifier("temperature")
                }
            }
            if let used = disk.used, let size = disk.capacity, let fill = disk.fill {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(storageBytes(disk.free)) free").font(.raidSection)
                    Bar(fraction: fill, height: 34, text: fill.formatted(.percent.precision(.fractionLength(0))))
                    Text("\(DockerStats.bytes(used)) of \(DockerStats.bytes(size)) used")
                        .font(.raidSmall).foregroundStyle(Color.raidMuted)
                }
            }
            HStack(spacing: 10) {
                Fact(label: Text("Read errors"),
                     value: disk.errors.map { $0 == 0 ? Text("None") : Text(verbatim: $0.formatted()) } ?? Text("Unknown"),
                     tint: (disk.errors ?? 0) > 0 ? .raidBad : .raidText).accessibilityIdentifier("readErrors")
                Fact(label: Text("Health"), value: health,
                     tint: disk.problem == .deviceError ? .raidBad : (disk.problem == .caution ? .raidWarning : .raidText))
            }
            .raidCard()
        }
    }

    private var health: Text {
        switch disk.problem {
        case .deviceError: Text("Drive error")
        case .caution: Text("Warning")
        default: Text("Good")
        }
    }
}

private struct LiveNetwork: View {
    let section: ReadSection<InterfaceReading>?

    var body: some View {
        Subpage(title: String(localized: "Network")) {
            switch section {
            case .loaded(let rows):
                if rows.isEmpty { MessageCard(symbol: "network", text: Text("No entries")) }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 14) {
                        IconRow(title: Text(verbatim: row.name), text: line(row)) {
                            IconDisc(symbol: "network")
                        } trailing: { EmptyView() }
                        if row.up != false { NetworkRates(row: row) }
                        Text("In total \(DockerStats.bytes(row.received)) received, \(DockerStats.bytes(row.sent)) sent")
                            .font(.raidSmall).foregroundStyle(Color.raidMuted)
                    }.raidCard()
                }
            case .unavailable(.denied):
                MessageCard(symbol: "lock", text: Text("This profile lacks the required read permissions."))
            case .unavailable, nil:
                MessageCard(symbol: "exclamationmark.triangle", text: Text("This section could not be loaded."))
            }
        }
    }

    private func line(_ row: InterfaceReading) -> Text? {
        var parts = [String]()
        if let address = row.address { parts.append(address) }
        if let speed = row.speed {
            parts.append(speed >= 1000 ? (Double(speed) / 1000).formatted(.number.precision(.fractionLength(0...1))) + " Gbit/s"
                         : "\(speed) Mbit/s")
        }
        if row.up == false { parts.append(String(localized: "Disconnected")) }
        return parts.isEmpty ? nil : Text(verbatim: parts.joined(separator: ", "))
    }
}

private struct LiveShare: View {
    let home: ServerHome
    let share: Share
    @AppStorage("server.viewOnly") private var viewOnly = false
    @Environment(\.openTool) private var openTool

    var body: some View {
        Subpage(title: share.name) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Fact(label: Text("Used space"), value: Text(verbatim: storageBytes(share.used)))
                        .accessibilityIdentifier("usedShare")
                    Fact(label: Text("Free space"), value: Text(verbatim: storageBytes(share.free)))
                }
                if let cache = share.cache { Detail("Uses cache", String(localized: cache ? "Yes" : "No")) }
            }.raidCard()
            if !viewOnly, home.tools?.offersFiles == true {
                Button { openTool(.files([share.name])) } label: { PillLabel(title: "Open files", symbol: "folder") }
                    .buttonStyle(.plain).accessibilityIdentifier("shareFiles")
            }
            if let page = AdminPage.share(share) { AdminButton(home: home, page: page, style: .soft) }
        }
    }
}

private struct LiveAlerts: View {
    let home: ServerHome
    let run: ServerUpdates?
    let value: Overview
    @State private var archive = false
    @AppStorage("server.viewOnly") private var viewOnly = false

    var body: some View {
        let allowed = !viewOnly && !archive && value.controlAreas.contains(.notifications)
        Subpage(title: String(localized: "Alerts")) {
            Tabs(items: [.init(value: false, title: "Unread", id: "alertsUnread"),
                         .init(value: true, title: "Archive", id: "alertsArchive")], selection: $archive)
            switch archive ? value.archived : value.unread {
            case .unavailable(.denied):
                MessageCard(symbol: "lock", text: Text("This profile lacks the required read permissions."))
            case .unavailable:
                MessageCard(symbol: "exclamationmark.triangle", text: Text("This section could not be loaded."))
            case .loaded(let rows):
                if rows.isEmpty {
                    if archive { MessageCard(symbol: "archivebox", text: Text("Nothing archived")) }
                    else { MessageCard(symbol: "checkmark", title: "All read", text: Text("There are no new alerts."), tint: .raidGood) }
                }
                ForEach(rows) { item in
                    HStack(spacing: 0) {
                        NavigationLink(value: ServerPage.notice(item.id, archived: archive)) {
                            NoticeCard(item: item, run: allowed ? run : nil, whole: false)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("notice-" + item.id)
                    }
                    .overlay(alignment: .trailing) {
                        if allowed {
                            ActionControl(run: run, action: .archive(item)) {
                                RoundLabel(symbol: "archivebox", fill: .raidSoft, size: 48)
                            }.padding(.trailing, 16)
                        }
                    }
                }
                if allowed, rows.count > 1 {
                    ActionControl(run: run, action: .archiveAll(rows)) {
                        SoftLabel(title: "Archive all", symbol: "archivebox", fill: .raidCard)
                    }
                }
            }
            AccessHint(home: home, value: value, area: .notifications)
        }
    }
}

struct NoticeCard: View {
    let item: Notice
    let run: ServerUpdates?
    let whole: Bool

    var body: some View {
        let alert = item.importance == "ALERT", info = item.importance == "INFO"
        HStack(alignment: .top, spacing: 14) {
            IconDisc(symbol: info ? "info" : "exclamationmark.triangle",
                     fill: info ? .raidSoft : (alert ? .raidDanger : .raidOrange),
                     tint: info ? .raidText : (alert ? .white : .ink))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.title).font(.raidTitle)
                Text(verbatim: item.subject).font(.raid(15))
                if !item.description.isEmpty {
                    Text(verbatim: item.description).font(.raid(15)).foregroundStyle(Color.raidMuted)
                        .lineLimit(whole ? nil : 3).accessibilityIdentifier(whole ? "noticeBody" : "")
                }
                if let date = item.date {
                    Text(verbatim: Moment.text(date)).font(.raidSmall).foregroundStyle(Color.raidMuted).padding(.top, 3)
                }
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, run == nil ? 0 : 58)
        }
        .raidCard(padding: 16)
    }
}
