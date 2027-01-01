// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

extension Color {
    static let raidBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 18/255, green: 17/255, blue: 17/255, alpha: 1)
            : UIColor(red: 244/255, green: 243/255, blue: 242/255, alpha: 1)
    })
    static let raidCard = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 31/255, green: 29/255, blue: 29/255, alpha: 1) : .white
    })
}

struct Summary: View {
    let origin: DashboardOrigin
    let value: Overview
    let layout: DashboardLayout
    let openStorage: (Storage.Area?) -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize = 46

    var body: some View {
        Group {
            VStack(spacing: 14) {
                serverCard
                if value.parityStatus == "FAILED" || (value.parityErrors ?? 0) > 0 {
                    Label("Check parity", systemImage: "exclamationmark.triangle.fill")
                }
                if let state = value.power?.state, state != .online, state != .unknown {
                    Label(state.label, systemImage: "exclamationmark.triangle.fill")
                }
                ForEach(value.warnings) { disk in
                    ReadLink(origin: origin, page: .drive(disk.id)) { DiskDetail(origin: origin, disk: disk) } label: {
                        warning(disk)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("warning-" + disk.name)
                }
                DashboardMetrics(origin: origin, value: value, layout: layout)
                if origin == .demo(.tower), !value.forecasts.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Storage forecast").font(.title2.bold())
                        ForEach(value.forecasts) { forecast in
                            Button { openStorage(forecast.isArray ? .array : .pools) } label: {
                                HStack {
                                    ForecastRow(item: forecast)
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
                                }
                                .frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("openForecast-" + forecast.id)
                        }
                    }
                    .padding(18).background(Color.raidCard, in: .rect(cornerRadius: 30))
                }
            }
        }
    }

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                if value.state == "STARTED" {
                    Text("Free in the array").font(.subheadline.weight(.medium))
                        .foregroundStyle(Color(red: 1, green: 0.89, blue: 0.81))
                    Text(verbatim: storageBytes(value.free))
                        .accessibilityIdentifier("serverSpace", isEnabled: origin == .server)
                        .font(.system(size: numberSize, weight: .bold)).tracking(-1.6)
                    if let used = value.used, let capacity = value.capacity {
                        Usage(used: used, total: capacity).font(.footnote)
                    } else {
                        HStack(spacing: 5) { Text("Used space"); Text("Unavailable") }.font(.footnote)
                    }
                } else if value.state == "STOPPED" {
                    Label("Array stopped", systemImage: "stop.circle").font(.title2.bold())
                } else {
                    Label("Check array", systemImage: "exclamationmark.triangle").font(.title2.bold())
                }
            }
            .padding(.horizontal, 6)
            Button { openStorage(nil) } label: {
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Text("View storage").font(.body.weight(.medium))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right")
                        .font(.title3.weight(.medium)).frame(width: 44, height: 44)
                        .foregroundStyle(Color.ink).background(.white, in: Circle())
                }
                .padding(6).padding(.leading, textSize.isAccessibilitySize ? 8 : 44)
                .background(.white.opacity(0.18), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("viewStorage")
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 356, alignment: .bottomLeading)
        .background {
            let shade = Color(red: 20/255, green: 9/255, blue: 5/255)
            ServerArt(motif: origin == .demo(.studio) ? .studio : .tower)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: shade.opacity(textSize.isAccessibilitySize ? 0.6 : 0), location: 0.27),
                        .init(color: shade.opacity(0.87), location: 0.72),
                        .init(color: shade.opacity(0.95), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
        }
        .clipShape(.rect(cornerRadius: 36))
        .shadow(color: .black.opacity(0.09), radius: 12, y: 7)
    }

    private func warning(_ disk: Overview.Disk) -> some View {
        HStack(spacing: 12) {
            Image(systemName: disk.problem == .hot || disk.problem == .warm ? "thermometer.high" : "exclamationmark.triangle")
                .font(.title3).foregroundStyle(disk.severe ? Color.white : Color.ink)
                .frame(width: 44, height: 44)
                .background(disk.severe ? Color(red: 214/255, green: 31/255, blue: 31/255) : Color.raidOrange, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                warningTitle(disk).font(.headline)
                ViewThatFits(in: .horizontal) {
                    HStack { warningDetails(disk) }
                    VStack(alignment: .leading) { warningDetails(disk) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.raidCard, in: .rect(cornerRadius: 36))
    }

    private func warningTitle(_ disk: Overview.Disk) -> Text {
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

    @ViewBuilder private func warningDetails(_ disk: Overview.Disk) -> some View {
        if let errors = disk.errors, errors > 0 {
            if errors == 1 { Text("1 read error") }
            else { Text("\(errors) read errors") }
        } else if !disk.sleeping && disk.celsius == nil {
            Text("Check drive")
        }
        if disk.sleeping || disk.celsius != nil { disk.temperatureText }
    }
}

private struct DashboardMetrics: View {
    let origin: DashboardOrigin
    let value: Overview
    let layout: DashboardLayout
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let visible = layout.visible
        // Pair only adjacent CPU and temperature readings in their original order.
        let paired = zip(visible, visible.dropFirst()).contains { $0 == .cpu && $1 == .temperature }
        let metrics = visible.filter { !paired || $0 != .temperature }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: textSize.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(metrics, id: \.self) { metric in
                Group {
                    if metric == .network, value.canReadNetwork {
                        ReadLink(origin: origin, page: .network) { NetworkDetail(origin: origin) } label: { card(metric, paired: paired, link: true) }
                    } else if metric == .battery, let power = value.power {
                        ReadLink(origin: origin, page: .power(power.name)) { PowerDetail(origin: origin, power: power) } label: { card(metric, paired: paired, link: true) }
                    } else {
                        card(metric, paired: paired, link: false)
                    }
                }
                .accessibilityIdentifier("metric-" + metric.rawValue)
            }
        }
        .buttonStyle(.plain)
    }

    private func card(_ metric: Metric, paired: Bool, link: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(metric == .memory ? "RAM" : metric.label)
                Spacer(minLength: 0)
                if metric == .cpu && paired {
                    Text(verbatim: reading(.temperature) ?? String(localized: "Unavailable"))
                        .accessibilityLabel("CPU temperature")
                        .accessibilityValue(Text(verbatim: reading(.temperature) ?? String(localized: "Unavailable")))
                } else if metric == .memory, let total = value.memoryTotal {
                    Text("of \(bytes(total))")
                } else if link {
                    Image(systemName: "chevron.right")
                }
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if let text = reading(metric) {
                Text(verbatim: text).font(.title2.bold()).tracking(-0.6)
            } else {
                Text("Unavailable").font(.headline)
            }
            if metric == .cpu, let cpu = value.cpu {
                Meter(used: Int64((cpu * 100).rounded()), total: 10_000)
            } else if metric == .memory, let total = value.memoryTotal, let available = value.memoryAvailable {
                Meter(used: total - available, total: total)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
        .padding(16)
        .background(Color.raidCard, in: .rect(cornerRadius: 24))
        .accessibilityElement(children: .combine)
    }

    private func reading(_ metric: Metric) -> String? {
        switch metric {
        case .cpu: return value.cpu.map { ($0 / 100).formatted(.percent) }
        case .temperature: return value.cpuCelsius.map { $0.formatted() + " °C" }
        case .memory:
            guard let total = value.memoryTotal, let available = value.memoryAvailable else { return nil }
            return bytes(total - available)
        case .network: return value.linkMbps.map { "\($0) Mbit/s" }
        case .battery: return value.battery.map { (Double($0) / 100).formatted(.percent) }
        }
    }
}

extension Overview.Disk {
    var displayName: String {
        let prefix = name.prefix(while: { $0.isLetter }).lowercased()
        let number = String(name.dropFirst(prefix.count))
        guard number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return name }
        if prefix == "disk", !number.isEmpty { return String(localized: "Disk \(number)") }
        if prefix == "parity" {
            return number.isEmpty ? String(localized: "Parity disk") : String(localized: "Parity disk \(number)")
        }
        return name
    }
}
