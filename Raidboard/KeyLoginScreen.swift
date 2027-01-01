// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// The switch in the settings. Both directions open a page, as the server takes part.
struct KeyLoginSetting: View {
    let model: any KeyLoginModel
    let server: String
    @State private var turning: Turn?
    private struct Turn: Identifiable { let on: Bool; var id: Bool { on } }

    var body: some View {
        Toggle(isOn: Binding(get: { model.active }, set: { turning = Turn(on: $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign in without a password").font(.raidTitle)
                Text("Face ID, Touch ID or your passcode open terminal and files")
                    .font(.raidSmall).foregroundStyle(Color.raidMuted)
            }
        }
        .tint(.raidOrange).accessibilityIdentifier("keyLogin")
        .onAppear { model.refresh() }
        .fullScreenCover(item: $turning, onDismiss: { model.close() }) { turn in
            KeyLoginPage(model: model, on: turn.on, server: server)
        }
    }
}

private struct KeyLoginPage: View {
    let model: any KeyLoginModel
    let on: Bool
    let server: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let connection = model.connection {
                    SSHSteps(model: connection, server: server, leave: { dismiss() })
                        .safeAreaInset(edge: .bottom) { if !on, stuck(connection.stage) { only } }
                } else {
                    AboutPage(title: "Sign in without a password") { content }
                }
            }
            .navigationTitle("Sign in without a password").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolClose { dismiss() } }
        }
        .foregroundStyle(Color.raidText).privacySensitive().coveredWhenInactive()
    }

    private func stuck(_ stage: SSHStage) -> Bool {
        switch stage {
        case .login, .failed, .ended: true
        default: false
        }
    }

    private var only: some View {
        Button { model.forget() } label: {
            SoftLabel(title: "Turn off only on this iPhone", symbol: "iphone", fill: .raidCard)
        }
        .buttonStyle(.raid).padding(.horizontal, Gutter.page).padding(.bottom, 12)
        .accessibilityIdentifier("keyLoginForget")
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .idle, .working:
            VStack(alignment: .leading, spacing: 20) {
                IconDisc(symbol: "key", size: 56)
                if on {
                    Text("Raidboard creates a key in the security chip of this iPhone and saves its public part on \(server). You need the root password one last time for this.")
                    Text("The secret part never leaves this iPhone. Face ID, Touch ID or your passcode unlocks it every time.")
                    Text("Restarting, shutting down and changing the plugin still need the root password, because Unraid’s web interface asks for it.")
                } else {
                    Text("Raidboard removes its key from \(server) and from this iPhone. Terminal and files then need the root password again.")
                }
                Button { if on { model.turnOn() } else { model.turnOff() } } label: {
                    PillLabel(title: on ? "Set up" : "Turn off", symbol: "arrow.right")
                }.buttonStyle(.raid).accessibilityIdentifier("keyLoginStart")
            }
            .font(.raidBody).raidCard()
        case .done:
            MessageCard(symbol: "checkmark", text: on
                ? Text("Done. Terminal and files now open without the root password.")
                : Text("Turned off. Terminal and files need the root password again."))
                .accessibilityElement(children: .combine).accessibilityIdentifier("keyLoginDone")
            Button { dismiss() } label: { PillLabel(title: "Done") }.buttonStyle(.raid).accessibilityIdentifier("keyLoginClose")
        case .failed(let problem):
            MessageCard(symbol: "exclamationmark.triangle", text: text(problem))
                .accessibilityIdentifier("keyLoginFailed")
            if problem != .unsupported {
                Button { if on { model.turnOn() } else { model.turnOff() } } label: {
                    PillLabel(title: "Try again", symbol: "arrow.clockwise")
                }.buttonStyle(.raid)
            }
            if !on { only }
        }
    }

    private func text(_ problem: KeyLoginStep.Problem) -> Text {
        switch problem {
        case .unsupported: Text("Set up a passcode on this iPhone first.")
        case .notSaved: Text("The server did not confirm the change. Nothing was changed on this iPhone.")
        case .refused: Text("The sign-in with the new key did not work. You can keep using the root password.")
        }
    }
}
