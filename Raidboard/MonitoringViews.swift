// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

enum TrafficMode {
    case single, stopped, active

    var hint: LocalizedStringKey {
        switch self {
        case .single: "A single reading shows totals only."
        case .stopped: "Start automatic refresh to see transfer rates."
        case .active: "Rates require two valid readings, usually ten seconds apart."
        }
    }
}

extension EnvironmentValues {
    @Entry var trafficMode: TrafficMode = .single
    // NavigationLink destinations outlive the snapshot that opened them.
    @Entry var serverInterfaces: ReadSection<InterfaceReading>? = nil
}

struct NetworkDetail: View {
    let origin: DashboardOrigin
    @Environment(\.serverInterfaces) private var serverInterfaces
    @Environment(\.trafficMode) private var trafficMode
    @State private var demo: ReadSection<InterfaceReading>?

    private var section: ReadSection<InterfaceReading>? {
        switch origin {
        case .server: serverInterfaces ?? .unavailable(.unavailable)
        case .demo: demo
        }
    }

    var body: some View {
        List {
            if case .loaded(let interfaces) = section {
                if interfaces.isEmpty { Text("No entries") }
                let hintRow = origin == .server ? interfaces.first(where: { $0.rates == nil })?.id : nil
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
                    } header: {
                        Text(verbatim: row.name).textCase(nil)
                    } footer: {
                        if row.id == hintRow {
                            Text(trafficMode.hint).accessibilityIdentifier("rateHint")
                        }
                    }
                }
            } else if case .unavailable(let failure) = section {
                switch failure {
                case .denied: Text("This profile lacks the required read permissions.")
                case .identity: Text("The response belongs to a different server.")
                default: Text("This section could not be loaded.")
                }
            } else { ProgressView() }
        }
        .navigationTitle("Network")
        .task(id: origin) {
            guard case .demo(let profile) = origin else { return }
            demo = nil
            do {
                let current = try DemoReader(profile: profile).interfaces()
                try Task.checkCancellation()
                demo = .loaded(current)
            } catch is CancellationError { return }
            catch { demo = .unavailable(error as? ReadFailure ?? .invalid) }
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
    let origin: DashboardOrigin
    let power: PowerReport

    var body: some View {
        List {
            Section(origin == .server ? "Status" : "Offline sample · Read only") {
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
