// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Charts
import SwiftUI

struct PluginScreen: View {
    let profile: DemoProfile
    @Environment(\.dismiss) private var dismiss
    @State private var report: PluginReport?
    @State private var error: ReadFailure?

    var body: some View {
        NavigationStack {
            List {
                if let report {
                    Section {
                        LabeledContent("Version", value: report.version)
                        if !report.histories.isEmpty {
                            NavigationLink {
                                HistoryScreen(report: report)
                            } label: { Label("History", systemImage: "chart.xyaxis.line") }
                            .accessibilityIdentifier("history")
                        } else { LabeledContent("History") { Text("Unavailable") } }
                    } footer: { Text("Offline sample · Read only") }
                    if !report.fans.isEmpty {
                        Section("Fans") {
                            ForEach(report.fans.indices, id: \.self) { i in
                                let fan = report.fans[i]
                                LabeledContent(fan.name, value: "\(fan.rpm) RPM")
                            }
                        }
                    }
                    ForEach(report.gpus.indices, id: \.self) { i in
                        let gpu = report.gpus[i]
                        Section("GPU") {
                            Text(verbatim: gpu.name)
                            if gpu.asleep { Text("Sleeping") }
                            else {
                                if let load = gpu.load, (0...100).contains(load) {
                                    LabeledContent("Load", value: (load / 100).formatted(.percent))
                                }
                                if let power = gpu.power, power >= 0 {
                                    LabeledContent("Power", value: power.formatted() + " W")
                                }
                            }
                        }
                    }
                    ForEach(report.pools.indices, id: \.self) { i in
                        let pool = report.pools[i]
                        Section("ZFS") {
                            LabeledContent(pool.name, value: pool.state)
                            if let used = pool.used, let size = pool.size, size > 0, (0...size).contains(used) {
                                LabeledContent("Used space", value: bytes(used) + " / " + bytes(size))
                            }
                        }
                    }
                    if !report.updates.isEmpty {
                        Section("Plugin updates") {
                            ForEach(report.updates.indices, id: \.self) { i in
                                let item = report.updates[i]
                                if let available = item.available {
                                    LabeledContent(item.name, value: item.installed + " → " + available)
                                }
                            }
                        }
                    }
                } else if let error {
                    switch error {
                    case .denied: Text("This profile lacks the required read permissions.")
                    case .unsupported: Text("Update the app to read this plugin version.")
                    case .unavailable: Text("The plugin is missing or its data is out of date.")
                    default: Text("This section could not be loaded.")
                    }
                } else { ProgressView() }
            }
            .navigationTitle("Raidboard Plugin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Close") { dismiss() }.accessibilityIdentifier("closePlugin") }
        }
        .task {
            do { report = try DemoReader(profile: profile).plugin() }
            catch { self.error = error as? ReadFailure ?? .invalid }
        }
    }
}

private struct HistoryScreen: View {
    let report: PluginReport
    @State private var period: HistoryPeriod

    init(report: PluginReport) {
        self.report = report
        _period = State(initialValue: HistoryPeriod.allCases.first { report.histories[$0] != nil } ?? .day)
    }

    private var cadence: LocalizedStringKey {
        switch period {
        case .day: "Every 5 minutes"
        case .week: "Every 30 minutes"
        case .weeks: "Every 3 hours"
        }
    }

    @State private var key = "cpu"

    private struct Sample: Identifiable {
        let id, segment: Int
        let date: Date
        let value: Double
    }

    private func points(_ history: PluginHistory) -> [Sample] {
        var segment = 0
        return (history.series[key] ?? []).enumerated().compactMap { index, value in
            guard let value else { segment += 1; return nil }
            let date = Date(timeIntervalSince1970: Double(history.start + history.step * Int64(index)))
            return Sample(id: index, segment: segment, date: date, value: value)
        }
    }

    var body: some View {
        List {
            Section {
                Picker("Period", selection: $period) {
                    Text("24 h").tag(HistoryPeriod.day)
                    Text("7 d").tag(HistoryPeriod.week)
                    Text("8 wk").tag(HistoryPeriod.weeks)
                }.pickerStyle(.segmented)
                Picker("Metric", selection: $key) {
                    Text("CPU").tag("cpu")
                    Text("Memory").tag("ram")
                    Text("Array").tag("use:array")
                    Text("Cache").tag("use:cache")
                    Text("CPU temperature").tag("cpuTemp")
                    Text(verbatim: "disk1").tag("temp:disk1")
                    Text(verbatim: "disk2").tag("temp:disk2")
                    Text(verbatim: "disk3").tag("temp:disk3")
                    Text("GPU load").tag("gpuLoad:0")
                }.pickerStyle(.menu).accessibilityIdentifier("historyMetric")
                if let history = report.histories[period], let samples = history.series[key],
                   samples.contains(where: { $0 != nil }) {
                    Text(cadence).font(.footnote).foregroundStyle(.secondary)
                    let start = Date(timeIntervalSince1970: Double(history.start))
                    let end = Date(timeIntervalSince1970: Double(history.start + Int64(samples.count - 1) * history.step))
                    let style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
                    Text(verbatim: start.formatted(style) + " – " + end.formatted(style))
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("historyRange")
                    let readings = points(history)
                    Chart(readings) { point in
                        LineMark(x: .value("Date", point.date),
                                 y: .value("Value", point.value),
                                 series: .value("Segment", point.segment))
                            .foregroundStyle(.tint)
                            .lineStyle(StrokeStyle(lineWidth: 1.6))
                    }
                    .chartXScale(domain: start...end)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                            AxisGridLine()
                            if period == .day {
                                AxisValueLabel(format: .dateTime.hour().minute())
                            } else {
                                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            }
                        }
                    }
                    .chartYAxisLabel(key.hasPrefix("temp:") || key == "cpuTemp" ? "°C" : "%")
                    .id(period)
                    .frame(height: 200)
                    .accessibilityIdentifier("historyChart")
                    if readings.count != samples.count {
                        Text("Gaps indicate missing readings.")
                            .font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("historyGaps")
                    }
                } else { Text("Unavailable") }
            }
            Section("Storage forecast") {
                if report.history == nil {
                    Text("Unavailable")
                } else if let days = report.history?.daysUntilFull(now: report.now) {
                    Text("Estimated to fill in \(Int(days.rounded(.up))) days")
                } else {
                    Text("No reliable warning of low space.")
                }
            }
        }
        .navigationTitle("History")
    }
}
