// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct Storage: View {
    let origin: DashboardOrigin
    let value: Overview
    let stale: Bool
    let openHistory: (() -> Void)?
    enum Area { case array, pools, shares }
    @MainActor @Observable final class Selection {
        var area: Area
        let forecast: Area?
        init(forecast: Area? = nil) {
            self.forecast = forecast
            area = forecast ?? .array
        }
        var choice: String?
    }
    @State private var selection: Selection

    init(origin: DashboardOrigin, value: Overview, selection: Selection = Selection(), stale: Bool = false,
         openHistory: (() -> Void)? = nil) {
        self.openHistory = openHistory
        self.stale = stale
        self.origin = origin
        self.value = value
        _selection = State(initialValue: selection)
    }
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize = 42

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                status.foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        tab(.array, "Array", "storageArray")
                        tab(.pools, "Pools", "storagePools")
                        tab(.shares, "Shares", "storageShares")
                    }
                }
                .scrollIndicators(.hidden)
                if selection.forecast == selection.area {
                    forecastCards(array: selection.area == .array)
                }
                switch selection.area {
                case .array:
                    card {
                        if value.state == "STARTED" {
                            Text("Still free").font(.subheadline).foregroundStyle(.secondary)
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .lastTextBaseline) {
                                    free
                                    Spacer()
                                    total
                                }
                                VStack(alignment: .leading) { free; total }
                            }
                        }
                        if let selected = value.selectedDisk(selection.choice) {
                            DiskColumns(disks: value.disks, selection: selected.id) { selection.choice = $0 }
                                .padding(.vertical, 10)
                            diskLink(selected, highlight: true)
                        } else {
                            Label("No array disks", systemImage: "internaldrive")
                        }
                    }
                    if selection.forecast != .array { forecastCards(array: true) }
                    if !value.parities.isEmpty {
                        card {
                            ParityReading(check: value.parity, stale: stale)
                            ForEach(value.parities) { disk in diskLink(disk) }
                            if case .demo(let profile) = origin {
                                NavigationLink { ParityHistoryScreen(profile: profile) } label: {
                                    historyLabel
                                }.accessibilityIdentifier("parity-history")
                            } else if let openHistory, !stale {
                                Button(action: openHistory) { historyLabel }
                                    .accessibilityIdentifier("serverParityHistory")
                            }
                        }
                    }
                case .pools:
                    if value.pools.isEmpty {
                        card { Label("No pools", systemImage: "externaldrive") }
                    }
                    ForEach(value.pools) { disk in poolLink(disk) }
                    if selection.forecast != .pools { forecastCards(array: false) }
                case .shares:
                    card { ShareRows(origin: origin, shares: value.shares, inCard: true) }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.raidBackground)
        .navigationTitle("Storage tab")
    }

    @ViewBuilder private func forecastCards(array: Bool) -> some View {
        if origin == .demo(.tower) {
            ForEach(value.forecasts.filter { $0.isArray == array }) { item in
                card {
                    Text("Storage forecast").font(.subheadline).foregroundStyle(.secondary)
                    ForecastRow(item: item).accessibilityIdentifier("forecast-" + item.id)
                }
            }
        }
    }

    private var historyLabel: some View {
        Label("Parity history", systemImage: "clock.arrow.circlepath")
            .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 12).background(Color.raidBackground, in: Capsule())
    }

    private var status: Text {
        let state: String = switch value.state {
        case "STARTED": String(localized: "Array running")
        case "STOPPED": String(localized: "Array stopped")
        default: String(localized: "Check array")
        }
        let count = value.disks.count + value.pools.count + value.parities.count
        return count == 1 ? Text("\(state), 1 drive") : Text("\(state), \(count) drives")
    }

    private var free: some View {
        Text(verbatim: storageBytes(value.free)).font(.system(size: amountSize, weight: .bold))
            .tracking(-1.3).fixedSize(horizontal: false, vertical: true)
    }

    private var total: some View {
        Group {
            if let capacity = value.capacity { Text("of \(bytes(capacity))") }
        }.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func tab(_ target: Area, _ title: LocalizedStringKey, _ id: String) -> some View {
        let active = selection.area == target
        return Button { selection.area = target } label: {
            Text(title).font(.body.weight(.medium))
                .foregroundStyle(active ? Color.raidCard : Color.primary)
                .padding(.horizontal, 18).frame(minHeight: 48)
                .background(active ? Color.primary : Color.raidCard, in: Capsule())
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.raidCard, in: .rect(cornerRadius: 30))
    }

    private func poolLink(_ disk: Overview.Disk) -> some View {
        ReadLink(origin: origin, page: .drive(disk.id)) {
            DiskDetail(origin: origin, disk: disk)
        } label: {
            card {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: disk.displayName).font(.title2.bold())
                        if !disk.statusLine.isEmpty {
                            Text(verbatim: disk.statusLine)
                                .foregroundStyle(disk.severe ? .red : disk.warning ? .orange : Color.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                LabeledContent {
                    if let size = disk.capacity { Text("of \(bytes(size))").foregroundStyle(.secondary) }
                } label: {
                    if let free = disk.free { Text("\(bytes(free)) free").font(.title2.bold()) }
                    else { Text("Unavailable") }
                }
                .padding(.top, 6)
                if let used = disk.used, let capacity = disk.capacity {
                    Usage(used: used, total: capacity)
                        .font(.subheadline.bold()).padding(.horizontal, 12).padding(.vertical, 9)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(Color.ink)
                        .background(alignment: .leading) {
                            GeometryReader { proxy in
                                Capsule().fill(Color.raidOrange).frame(width: proxy.size.width * (disk.fill ?? 0))
                            }
                            .background(Color(white: 0.9), in: Capsule())
                        }
                }
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("drive-" + disk.name)
    }

    private func diskLink(_ disk: Overview.Disk, highlight: Bool = false) -> some View {
        ReadLink(origin: origin, page: .drive(disk.id)) {
            DiskDetail(origin: origin, disk: disk)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if highlight, let used = disk.used, let total = disk.capacity {
                        Usage(used: used, total: total).font(.subheadline.bold())
                    } else if let size = disk.capacity {
                        Text(verbatim: bytes(size)).font(.headline)
                    } else {
                        Text("Unavailable")
                    }
                    Text(verbatim: disk.storageDescription).font(.subheadline.weight(.medium))
                        .foregroundStyle(disk.severe ? .red : disk.warning ? .orange : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.right").font(.title3.bold())
                    .frame(width: 46, height: 46).foregroundStyle(Color.raidCard)
                    .background(Color.primary, in: Circle()).accessibilityHidden(true)
            }
            .padding(.leading, highlight ? 16 : 0).padding(7)
            .background(highlight ? Color.raidBackground : .clear, in: .rect(cornerRadius: 31))
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("drive-" + disk.name)
    }
}

private struct DiskColumns: View {
    let disks: [Overview.Disk]
    let selection: String
    let choose: (String) -> Void
    @ScaledMetric(relativeTo: .caption) private var minimum: CGFloat = 48
    @ScaledMetric(relativeTo: .caption) private var labelHeight: CGFloat = 22

    var body: some View {
        GeometryReader { bounds in
            let count = CGFloat(disks.count)
            let fitting = (bounds.size.width - 8 * (count - 1)) / max(1, count)
            let width = max(minimum, min(84, fitting))
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(disks) { disk in
                            column(disk).frame(width: width).id(disk.id)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onAppear { reader.scrollTo(selection, anchor: .center) }
            }
        }
        .frame(height: 168 + labelHeight + 4)
    }

    private func column(_ disk: Overview.Disk) -> some View {
        let active = disk.id == selection
        let color: Color = active ? .raidOrange : disk.sleeping ? .secondary : .primary
        let percent = disk.fill?.formatted(.percent.precision(.fractionLength(0)))
        return Button { choose(disk.id) } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .bottom) {
                    Capsule().fill(Color.raidBackground)
                    if let fill = disk.fill, fill > 0 {
                        Capsule().fill(color).frame(height: max(38, 160 * fill))
                    }
                    Group {
                        if disk.sleeping {
                            Image(systemName: "moon").font(.headline)
                        } else {
                            Text(verbatim: percent ?? "—").font(.caption.bold())
                                .lineLimit(1).minimumScaleFactor(0.65)
                        }
                    }
                    .foregroundStyle((disk.fill ?? 0) <= 0 ? Color.primary : active ? .ink : .raidCard)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .padding(.bottom, max(0, 160 * (disk.fill ?? 0) - 38))
                }
                .frame(height: 160)
                .padding(4)
                .overlay { Capsule().strokeBorder(active ? Color.primary : .clear, lineWidth: 2) }
                Text(verbatim: disk.displayName).font(.caption.weight(active ? .bold : .regular))
                    .foregroundStyle(active ? .primary : .secondary)
                    .lineLimit(1).minimumScaleFactor(0.75).frame(height: labelHeight)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: disk.storageDescription + ", " + (percent ?? String(localized: "Unavailable"))))
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("select-" + disk.id)
    }
}

extension Overview.Disk {
    var storageDescription: String {
        [displayName, statusLine].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var statusLine: String {
        var parts: [String] = []
        if sleeping { parts.append(String(localized: "Sleeping")) }
        else if let celsius { parts.append("\(celsius) °C") }
        if let errors, errors > 0 {
            parts.append(errors == 1 ? String(localized: "1 read error") : String(localized: "\(errors) read errors"))
        }
        switch problem {
        case .deviceError: parts.append(String(localized: "Drive error"))
        case .hot: parts.append(String(localized: "Too hot"))
        case .warm, .caution: parts.append(String(localized: "Warning"))
        case .readErrors, nil: break
        }
        return parts.joined(separator: ", ")
    }
}
