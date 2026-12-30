// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct ParityHistoryScreen: View {
    let profile: DemoProfile
    @State private var runs: [ParityRun]?
    @State private var unavailable = false

    var body: some View {
        List {
            if unavailable {
                Text("This section could not be loaded.")
            } else if let runs {
                if runs.isEmpty { Text("No recorded parity checks.") }
                ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                    Section {
                        parityStatus(run.status)
                        if let duration = run.duration {
                            LabeledContent("Duration", value: Duration.seconds(duration).formatted(.time(pattern: .hourMinuteSecond)))
                        }
                        if let speed = run.bytesPerSecond {
                            LabeledContent("Speed", value: bytes(speed) + "/s")
                        }
                        LabeledContent("Errors", value: run.errors?.formatted() ?? String(localized: "Unknown"))
                    } header: {
                        Text(run.date.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("Parity history")
        .task {
            do { runs = try DemoReader(profile: profile).parityRuns() }
            catch { unavailable = true }
        }
    }
}

@ViewBuilder func parityStatus(_ status: String) -> some View {
    switch status {
    case "COMPLETED": Text("Completed")
    case "NEVER_RUN": Text("Never run")
    case "RUNNING": Text("Running")
    case "PAUSED": Text("Paused")
    case "FAILED": Text("Failed")
    case "CANCELLED": Text("Canceled")
    default: Text("Unknown")
    }
}

struct SavedSMARTScreen: View {
    let profile: DemoProfile
    let disk: Overview.Disk
    @State private var sample: SavedSMART?
    @State private var failure: ReadFailure?

    var body: some View {
        List {
            if let sample {
                Section {
                    if disk.sleeping || sample.asleep { Text("Saved reading · Drive asleep") }
                    else { Text("Saved reading") }
                    Text(Date(timeIntervalSince1970: Double(sample.time)).formatted(date: .abbreviated, time: .standard))
                        .foregroundStyle(.secondary)
                    LabeledContent("SMART status") {
                        switch sample.health {
                        case "ok": Text("Passed")
                        case "failed": Text("Failed").foregroundStyle(.red)
                        default: Text("Unknown")
                        }
                    }
                } header: { Text(verbatim: disk.name) }
                Section("Raw values") {
                    ForEach(Array(sample.rows.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: row.name).font(.headline)
                            Text(verbatim: row.raw).monospacedDigit()
                            switch row.level {
                            case .critical: Label("Critical", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                            case .warning: Label("Warning", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            case .normal: EmptyView()
                            }
                        }
                    }
                }
            } else if let failure {
                switch failure {
                case .denied: Text("This profile lacks the required read permissions.")
                case .identity: Text("The response belongs to a different server.")
                case .unsupported: Text("Update the app to read this plugin version.")
                case .unavailable: Text("No saved SMART data for this drive.")
                default: Text("This section could not be loaded.")
                }
            } else { ProgressView() }
        }
        .navigationTitle("SMART")
        .task {
            do { sample = try DemoReader(profile: profile).smart(for: disk) }
            catch { failure = error as? ReadFailure ?? .invalid }
        }
    }
}
