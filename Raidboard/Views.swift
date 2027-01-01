// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

func bytes(_ value: Int64) -> String {
    let units: [(Int64, String)] = [(1_000_000_000_000, "TB"), (1_000_000_000, "GB"),
                                    (1_000_000, "MB"), (1_000, "KB"), (1, "B")]
    let (unit, label) = units.first { value >= $0.0 } ?? (1, "B")
    return (Double(value) / Double(unit)).formatted(.number.precision(.fractionLength(0...2))) + " " + label
}

func storageBytes(_ value: Int64?) -> String {
    value.map { DockerStats.bytes($0) } ?? String(localized: "Unavailable")
}

struct Usage: View {
    let used, total: Int64
    var body: some View {
        let tb: Int64 = 1_000_000_000_000
        if used % tb == 0 && total % tb == 0 {
            Text("\(used / tb) of \(total / tb) TB used")
        } else {
            Text(verbatim: DockerStats.bytes(used) + " / " + DockerStats.bytes(total))
        }
    }
}

struct Meter: View {
    let used: Int64
    let total: Int64

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.gray.opacity(0.35))
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.raidOrange)
                        .frame(width: proxy.size.width * CGFloat(StorageReading.valid(used, for: total) ?? 0) / CGFloat(max(1, total)))
                }
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }
}

extension Overview.Disk {
    var temperatureText: Text {
        if sleeping { return Text("Sleeping") }
        if let celsius { return Text(verbatim: "\(celsius) °C") }
        return Text("Unavailable")
    }
}

struct DiskDetail: View {
    let origin: DashboardOrigin
    let disk: Overview.Disk

    var body: some View {
        List {
            Section(origin.sectionTitle) {
                if disk.warning {
                    Label("Check drive", systemImage: "exclamationmark.triangle.fill")
                }
                LabeledContent("Temperature") { disk.temperatureText }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Temperature")
                    .accessibilityValue(disk.temperatureText)
                    .accessibilityIdentifier("temperature")
                LabeledContent("Read errors", value: disk.errors?.formatted() ?? String(localized: "Unavailable"))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Read errors")
                    .accessibilityValue(Text(verbatim: disk.errors?.formatted() ?? String(localized: "Unavailable")))
                    .accessibilityIdentifier("readErrors")
                LabeledContent("Free space", value: storageBytes(disk.free))
                if let capacity = disk.capacity { LabeledContent("Capacity", value: bytes(capacity)) }
            }
            if case .demo(let profile) = origin, profile == .tower {
                NavigationLink { SavedSMARTScreen(profile: profile, disk: disk) } label: {
                    Label("SMART", systemImage: "waveform.path.ecg")
                }.accessibilityIdentifier("smart-report")
            }
        }
        .navigationTitle(disk.name)
    }
}

struct ServiceLabel: View {
    let service: Overview.Service

    var body: some View {
        LabeledContent {
            switch service.state {
            case .running: Text("Running")
            case .stopped: Text("Stopped")
            case .paused: Text("Paused")
            case .crashed: Text("Crashed")
            case .unknown: Text("Unknown")
            }
        } label: {
            VStack(alignment: .leading) {
                Text(service.name)
                if service.update { Text("Update available").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}
