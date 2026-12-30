// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct NetworkDetail: View {
    let profile: DemoProfile
    @State private var interfaces: [InterfaceReading]?
    @State private var failure: ReadFailure?

    var body: some View {
        List {
            if let interfaces {
                if interfaces.isEmpty { Text("No entries") }
                ForEach(interfaces) { row in
                    Section {
                        if let address = row.address {
                            HStack {
                                Text("Address")
                                Spacer()
                                Text(verbatim: address).foregroundStyle(.secondary)
                            }
                        }
                        if let up = row.up {
                            LabeledContent("Status") {
                                if up { Text("Connected") } else { Text("Disconnected") }
                            }
                        }
                        if let speed = row.speed {
                            LabeledContent("Link speed", value: String(speed) + " Mbit/s")
                        }
                        rate("Receiving", row.rates?.received, symbol: "arrow.down.circle")
                        rate("Sending", row.rates?.sent, symbol: "arrow.up.circle")
                        LabeledContent("Total received", value: bytes(row.received))
                        LabeledContent("Total sent", value: bytes(row.sent))
                    } header: { Text(verbatim: row.name).textCase(nil) }
                }
            } else if let failure {
                switch failure {
                case .denied: Text("This profile lacks the required read permissions.")
                case .identity: Text("The response belongs to a different server.")
                default: Text("This section could not be loaded.")
                }
            } else { ProgressView() }
        }
        .navigationTitle("Network")
        .task(id: profile) {
            interfaces = nil
            failure = nil
            do {
                let current = try DemoReader(profile: profile).interfaces()
                try Task.checkCancellation()
                interfaces = current
            } catch is CancellationError { return }
            catch { failure = error as? ReadFailure ?? .invalid }
        }
    }

    private func rate(_ title: LocalizedStringKey, _ value: Int64?, symbol: String) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            if let value { Text(verbatim: bytes(value) + "/s").monospacedDigit() }
            else { Text("Unavailable").foregroundStyle(.secondary) }
        }
    }
}

extension PowerReport.State {
    var label: LocalizedStringKey {
        switch self {
        case .online: "Online"
        case .onBattery: "UPS on battery"
        case .low: "Low battery"
        case .replace: "Replace battery"
        case .disconnected: "Disconnected"
        case .unknown: "Unknown"
        }
    }
}

struct PowerDetail: View {
    let power: PowerReport

    var body: some View {
        List {
            Section("Offline sample · Read only") {
                if let name = power.name { Text(verbatim: name).font(.headline) }
                Label(power.state.label, systemImage: power.state == .online ? "powerplug" : "battery.25percent")
            }
            if power.state != .disconnected {
                Section {
                    LabeledContent("UPS battery", value: percent(power.charge))
                    LabeledContent("Estimated runtime") {
                        if let runtime = power.runtime {
                            Text(verbatim: Duration.seconds(runtime).formatted(.time(pattern: .hourMinuteSecond)))
                        } else { Text("Unavailable") }
                    }
                    LabeledContent("Load", value: percent(power.load))
                    HStack {
                        Text("Power")
                        Spacer()
                        if let watts = power.watts { Text(verbatim: watts.formatted() + " W").foregroundStyle(.secondary) }
                        else { Text("Unavailable") }
                    }
                }
            }
        }
        .navigationTitle("UPS battery")
    }

    private func percent(_ value: Int?) -> String {
        value.map { (Double($0) / 100).formatted(.percent) } ?? String(localized: "Unavailable")
    }
}
