// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct DemoLockScreen: View {
    @Environment(OverviewStore.self) private var store
    @Environment(\.scenePhase) private var lifecycle
    let close: () -> Void

    private var feedback: LocalizedStringKey? {
        switch store.demoLock.feedback {
        case .canceled: "Canceled"
        case .denied: "Unlock denied."
        case .unavailable: "Unlock unavailable."
        case .expired: "Request expired. Try again."
        case .approved, nil: nil
        }
    }

    var body: some View {
        let session = store.sessionID
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(Color.raidOrange)
                        .frame(width: 76, height: 76)
                        .background(Color.ink, in: Circle())
                        .accessibilityHidden(true)
                    Text("Demo locked").font(.title.bold())
                    Text("This simulation uses no device passcode or biometrics.")
                        .foregroundStyle(.secondary)
                    if let request = store.demoLock.attempt {
                        Text("Choose a sample response within 30 seconds.")
                            .font(.subheadline)
                        VStack(spacing: 14) {
                            Button("Approve") { finish(request.id, .approved) }
                                .buttonStyle(.borderedProminent)
                                .accessibilityIdentifier("approveUnlock")
                            Button("Deny") { finish(request.id, .denied) }
                                .accessibilityIdentifier("denyUnlock")
                            Button("Simulate unavailability") { finish(request.id, .unavailable) }
                                .accessibilityIdentifier("unavailableUnlock")
                            Button("Cancel", role: .cancel) { finish(request.id, .canceled) }
                                .accessibilityIdentifier("cancelUnlock")
                        }
                        .buttonStyle(.bordered)
                        .task(id: request.id) {
                            do {
                                try await Task.sleep(until: request.deadline, clock: .continuous)
                                try Task.checkCancellation()
                                finish(request.id, .expired)
                            } catch { return }
                        }
                    } else {
                        if let feedback {
                            Text(feedback).font(.headline).accessibilityIdentifier("unlockFeedback")
                        }
                        Button("Simulate unlock") {
                            guard lifecycle == .active else { return }
                            _ = store.requestUnlock(for: session)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("requestUnlock")
                        Text("The demo locks again when you switch profiles or spend more than 30 seconds in the background. Closing the demo ends the simulation.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .controlSize(.large)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Offline simulation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Close demo") {
                    guard lifecycle == .active, store.sessionID == session else { return }
                    close()
                }.accessibilityIdentifier("closeDemo")
            }
        }
    }

    private func finish(_ id: UUID, _ result: DemoLock.Result) {
        guard lifecycle == .active else { return }
        store.finishUnlock(id, result: result)
    }
}
