// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct PracticeScreen: View {
    let profile: DemoProfile
    let store: OverviewStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var lifecycle
    @State private var practice = Practice()

    var body: some View {
        let session = store.sessionID
        NavigationStack {
            List {
                Section {
                    Label("Offline simulation", systemImage: "lock.fill").font(.headline)
                    Text("Only the examples here change. Closing this screen resets them.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let pending = practice.pending {
                    Section {
                        LabeledContent("Profile", value: profile.name)
                        LabeledContent("Target", value: pending.target.name)
                        if pending.wasRunning {
                            Text("Simulate stopping this service?")
                        } else {
                            Text("Simulate starting this service?")
                        }
                        Button("Confirm simulation") {
                            guard lifecycle == .active, session == store.sessionID, store.canPractice else { return }
                            practice.confirm(pending, profile: profile)
                        }.accessibilityIdentifier("practice-confirm")
                        Button("Cancel", role: .cancel) { practice.cancel() }
                            .accessibilityIdentifier("practice-cancel")
                    }
                } else if profile == .tower {
                    ForEach(Practice.Target.allCases, id: \.self) { target in
                        Section {
                            let running = practice.isRunning(target)
                            LabeledContent {
                                Text(running ? "Running" : "Stopped")
                            } label: {
                                Label(target.name, systemImage: target == .container ? "shippingbox" : "desktopcomputer")
                            }
                            Button {
                                guard lifecycle == .active, session == store.sessionID, store.canPractice else { return }
                                practice.begin(target, profile: profile)
                            } label: {
                                if running { Label("Simulate stop", systemImage: "stop.circle") }
                                else { Label("Simulate start", systemImage: "play.circle") }
                            }
                            .accessibilityIdentifier("practice-" + target.rawValue)
                        } header: {
                            if target == .container { Text("Docker") }
                            else { Text("Virtual machines") }
                        }
                    }
                }
            }
            .navigationTitle("Practice actions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Close") { dismiss() }.accessibilityIdentifier("practice-close")
            }
            .onChange(of: lifecycle) { _, state in
                if state != .active { practice = Practice() }
            }
        }
    }
}
