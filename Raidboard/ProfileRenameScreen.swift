// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct ProfileRenameScreen: View {
    let store: any ProfileStorage
    @State private var draft: ProfileRename
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var lifecycle
    @FocusState private var focused: Bool

    init(server: SavedServer, store: any ProfileStorage) {
        self.store = store
        _draft = State(initialValue: ProfileRename(server: server))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("New name", text: $draft.text)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("profileNewName")
                            .focused($focused)
                            .submitLabel(.done)
                            .onSubmit { focused = false }
                        if !draft.text.isEmpty {
                            Button {
                                draft.text = ""
                                focused = true
                            } label: {
                                Label("Clear name", systemImage: "xmark.circle.fill")
                                    .labelStyle(.iconOnly)
                                    .foregroundStyle(.secondary)
                            }.buttonStyle(.borderless)
                                .accessibilityIdentifier("clearProfileName")
                        }
                    }.disabled(draft.busy || draft.issue == .changed)
                } header: {
                    Text("Profile name")
                } footer: {
                    if let issue = draft.issue ?? (draft.proposed == nil ? ProfileIssue.name : nil) {
                        Text(issue.message).foregroundStyle(.red)
                            .accessibilityIdentifier("profileRenameIssue")
                    } else {
                        Text("Only the name on this device changes.")
                    }
                }
                Section("Address") {
                    Text(verbatim: draft.server.hostname).font(.headline)
                    Text(verbatim: draft.server.origin).font(.callout.monospaced())
                    if let other = draft.server.alternate {
                        Text(verbatim: other.origin).font(.callout.monospaced())
                    }
                }
                if draft.busy { ProgressView() }
            }
            .navigationTitle("Rename profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        draft.cancel()
                        dismiss()
                    }.accessibilityIdentifier("cancelProfileName")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard lifecycle == .active else { return }
                        focused = false
                        draft.submit(to: store)
                    }.disabled(!draft.canSave)
                        .accessibilityIdentifier("saveProfileName")
                }
            }
        }
        .coveredWhenInactive()
        .onChange(of: lifecycle) { _, state in
            if state == .background { draft.cancel(); dismiss() }
        }
        .onChange(of: draft.saved) { _, saved in
            if saved != nil { dismiss() }
        }
        .onDisappear { draft.cancel() }
    }
}
