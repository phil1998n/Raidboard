// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct LiveStorage: View {
    let home: ServerHome
    let run: ServerUpdates?
    let value: Overview
    @Bindable var selection: Storage.Selection
    let openHistory: (() -> Void)?
    @AppStorage("server.viewOnly") private var viewOnly = false
    @Environment(\.liveStatus) private var status
    @ScaledMetric(relativeTo: .largeTitle) private var amount = 42

    private var allowed: Bool { !viewOnly && value.controlAreas.contains(.array) }

    var body: some View {
        LivePage(title: Text("Storage tab"), subtitle: line) {
            let options = [ArrayAction.check, .correct, .stop].filter { value.arrayTarget.permits($0) }
            if allowed, !options.isEmpty {
                Menu {
                    ForEach(options, id: \.self) { ActionButton(run: run, action: .array($0, value.arrayTarget)) }
                } label: { RoundLabel(symbol: "ellipsis") }
                .accessibilityLabel("Manage array").accessibilityIdentifier("arrayOptions")
            }
        } content: {
            Tabs(items: [.init(value: .array, title: "Array", id: "storageArray"),
                         .init(value: .pools, title: "Pools", id: "storagePools"),
                         .init(value: .shares, title: "Shares", id: "storageShares")], selection: $selection.area)
            switch selection.area {
            case .array: array
            case .pools:
                if value.pools.isEmpty { MessageCard(symbol: "externaldrive", text: Text("No pools")) }
                ForEach(value.pools) { pool($0) }
            case .shares: ShareCard(shares: value.shares)
            }
        }
    }

    private var line: Text {
        let state: String = switch value.state {
        case "STARTED": String(localized: "Array running")
        case "STOPPED": String(localized: "Array stopped")
        default: String(localized: "Check array")
        }
        let count = value.disks.count + value.pools.count + value.parities.count
        return count == 1 ? Text("\(state), 1 drive") : Text("\(state), \(count) drives")
    }

    // MARK: Array

    @ViewBuilder private var array: some View {
        VStack(alignment: .leading, spacing: 20) {
            if value.state == "STARTED" {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Still free").font(.raidLabel).foregroundStyle(Color.raidMuted)
                        Text(verbatim: storageBytes(value.free))
                            .font(.custom("InstrumentSans-Regular", fixedSize: min(amount, 70)).weight(.semibold))
                            .tracking(-1.2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let capacity = value.capacity {
                        Text("of \(DockerStats.bytes(capacity))").font(.raidBody).foregroundStyle(Color.raidMuted)
                    }
                }
            }
            if let selected = value.selectedDisk(selection.choice) {
                DiskCapsules(disks: value.disks, selected: selected.id) { selection.choice = $0 }
                NavigationLink(value: ServerPage.drive(selected.id)) { chosen(selected) }
                    .buttonStyle(.plain).accessibilityIdentifier("drive-" + selected.name)
            } else {
                Label("No array disks", systemImage: "internaldrive").font(.raidBody)
            }
        }
        .raidCard()

        if allowed, value.arrayTarget.permits(.start) {
            ActionControl(run: run, action: .array(.start, value.arrayTarget)) {
                PillLabel(title: "Start array", symbol: "play.fill")
            }
        }

        if !value.parities.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                ParitySummary(check: value.parity)
                if allowed, value.parity.active {
                    HStack(spacing: 10) {
                        ForEach([ArrayAction.pause, .resume, .cancel].filter { value.arrayTarget.permits($0) }, id: \.self) { item in
                            ActionControl(run: run, action: .array(item, value.arrayTarget)) {
                                SoftLabel(title: item == .cancel ? "Cancel" : item.title, symbol: item.icon)
                            }
                        }
                    }
                }
                ForEach(value.parities) { disk in
                    NavigationLink(value: ServerPage.drive(disk.id)) { DiskLine(disk: disk) }
                        .buttonStyle(.plain).accessibilityIdentifier("drive-" + disk.name)
                }
                if let openHistory, !status.failed {
                    Button(action: openHistory) { SoftLabel(title: "Parity history", symbol: "clock.arrow.circlepath") }
                        .buttonStyle(.plain).accessibilityIdentifier("serverParityHistory")
                }
            }
            .raidCard()
        }
        AccessHint(home: home, value: value, area: .array)
    }

    private func chosen(_ disk: Overview.Disk) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let used = disk.used, let total = disk.capacity {
                    Text("\(DockerStats.bytes(used)) of \(DockerStats.bytes(total)) used")
                        .font(.raid(15, .semibold, relativeTo: .subheadline))
                } else {
                    Text(verbatim: storageBytes(disk.capacity)).font(.raid(15, .semibold, relativeTo: .subheadline))
                }
                Text(verbatim: disk.storageDescription).font(.raid(14, .medium, relativeTo: .subheadline))
                    .foregroundStyle(disk.lineColor)
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            IconDisc(symbol: "arrow.right", fill: .raidText, tint: .raidOnAction, size: 50)
        }
        .padding(.leading, 22).padding(7).padding(.leading, -7)
        .background(Color.raidSoft, in: .rect(cornerRadius: 32))
        .contentShape(.rect(cornerRadius: 32))
    }

    private func pool(_ disk: Overview.Disk) -> some View {
        NavigationLink(value: ServerPage.drive(disk.id)) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: disk.displayName).font(.raidSection)
                        if !disk.statusLine.isEmpty {
                            Text(verbatim: disk.statusLine).font(.raid(15)).foregroundStyle(disk.lineColor)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Chevron()
                }
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    Text("\(storageBytes(disk.free)) free").font(.raidHeadline).tracking(-0.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let size = disk.capacity {
                        Text("of \(DockerStats.bytes(size))").font(.raidSmall).foregroundStyle(Color.raidMuted)
                    }
                }
                if let used = disk.used, let size = disk.capacity, let fill = disk.fill {
                    Bar(fraction: fill, height: 34,
                        text: String(localized: "\(DockerStats.bytes(used)) of \(DockerStats.bytes(size)) used"))
                }
            }
            .multilineTextAlignment(.leading)
            .raidCard()
        }
        .buttonStyle(.plain).accessibilityIdentifier("drive-" + disk.name)
    }
}

extension Overview.Disk {
    var lineColor: Color { severe ? .raidBad : (warning ? .raidWarning : .raidMuted) }
}

struct DiskLine: View {
    let disk: Overview.Disk
    var body: some View {
        let text = [storageBytes(disk.capacity), disk.statusLine].filter { !$0.isEmpty }.joined(separator: ", ")
        IconRow(title: Text(verbatim: disk.displayName), text: Text(verbatim: text), textTint: disk.lineColor) {
            IconDisc(symbol: "internaldrive")
        } trailing: { Chevron() }
    }
}

struct ShareCard: View {
    let shares: ReadSection<Share>

    var body: some View {
        switch shares {
        case .unavailable(.denied):
            MessageCard(symbol: "lock", text: Text("This profile lacks the required read permissions."))
        case .unavailable:
            MessageCard(symbol: "exclamationmark.triangle", text: Text("This section could not be loaded."))
        case .loaded(let rows) where rows.isEmpty:
            MessageCard(symbol: "folder", text: Text("No entries"))
        case .loaded(let rows):
            VStack(spacing: 18) {
                ForEach(rows) { share in
                    NavigationLink(value: ServerPage.share(share.id)) {
                        IconRow(title: Text(verbatim: share.name), text: nil) {
                            IconDisc(symbol: "folder")
                        } trailing: {
                            if let free = share.free {
                                Text("\(DockerStats.bytes(free)) free").font(.raid(15, .semibold, relativeTo: .subheadline))
                            }
                        }
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("share-" + share.id)
                }
            }
            .raidCard()
        }
    }
}

/// Up to five disks fill the width. More of them scroll sideways.
private struct DiskCapsules: View {
    let disks: [Overview.Disk]
    let selected: String
    let choose: (String) -> Void
    @ScaledMetric(relativeTo: .caption) private var minimum: CGFloat = 50
    @ScaledMetric(relativeTo: .caption) private var label: CGFloat = 20
    private let tall: CGFloat = 168

    var body: some View {
        GeometryReader { bounds in
            let gap: CGFloat = 10
            let count = CGFloat(disks.count)
            let fitting = disks.count <= 5 ? (bounds.size.width - gap * (count - 1)) / max(1, count)
                : (bounds.size.width - gap * 5) / 5.5
            let width = max(minimum, min(84, fitting))
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: gap) {
                        ForEach(disks) { disk in column(disk).frame(width: width).id(disk.id) }
                    }
                }
                .scrollIndicators(.hidden)
                .onAppear { reader.scrollTo(selected, anchor: .center) }
            }
        }
        .frame(height: tall + 8 + 6 + label)
    }

    private func column(_ disk: Overview.Disk) -> some View {
        let active = disk.id == selected
        let percent = disk.fill?.formatted(.percent.precision(.fractionLength(0)))
        return Button { choose(disk.id) } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 20).fill(Color.raidSoft)
                    if let fill = disk.fill {
                        RoundedRectangle(cornerRadius: 20)
                            .fill(active ? Color.raidOrange : (disk.sleeping ? .raidMuted : .raidText))
                            .frame(height: tall * max(0.24, min(1, fill)))
                            .overlay(alignment: .top) {
                                Group {
                                    if disk.sleeping { Image(systemName: "moon").font(.system(size: 16, weight: .medium)) }
                                    else {
                                        Text(verbatim: percent ?? "–").font(.raid(14, .medium, relativeTo: .caption))
                                            .lineLimit(1).minimumScaleFactor(0.6)
                                    }
                                }
                                .foregroundStyle(active ? Color.ink : .raidCard).padding(.top, 12).padding(.horizontal, 2)
                            }
                    }
                }
                .frame(height: tall)
                .padding(4)
                .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(active ? Color.raidText : .clear, lineWidth: 2) }
                Text(verbatim: disk.displayName)
                    .font(.raid(14, active ? .medium : .regular, relativeTo: .caption))
                    .foregroundStyle(active ? Color.raidText : .raidMuted)
                    .lineLimit(1).minimumScaleFactor(0.7).frame(height: label)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: disk.storageDescription + ", " + (percent ?? String(localized: "Unavailable"))))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("select-" + disk.id)
    }
}
