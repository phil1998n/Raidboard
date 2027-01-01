// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct SavedServerScreen: View {
    let store: any ProfileStorage
    enum Choice { case primary, alternate, add }
    let choose: (SavedServer, Choice) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var lifecycle
    @State private var servers: [SavedServer]?
    @State private var editing: SavedServer?
    @State private var removal: SavedServer?
    @State private var detaching: SavedServer?
    @State private var issue: ProfileIssue?
    @State private var operation = Operation()

    private struct Operation: Equatable {
        let id = UUID()
        var deleting: SavedServer?
        var detaching: SavedServer?
    }

    var body: some View {
        NavigationStack {
            List {
                if let issue {
                    Text(issue.message).foregroundStyle(.red)
                    Button("Try again") { reload() }
                } else if let servers {
                    if servers.isEmpty {
                        Text("No saved servers on this device.").accessibilityIdentifier("emptyProfiles")
                    } else {
                        ForEach(servers) { server in
                            Section {
                                Button { open(server, .primary) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(verbatim: server.name).font(.headline)
                                        if server.alternate != nil { Text("Primary address").font(.caption) }
                                        Text(verbatim: server.origin).font(.callout.monospaced())
                                        Text(verbatim: server.hostname).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }.accessibilityIdentifier("chooseProfile")
                                if let other = server.alternate {
                                    Button { open(server, .alternate) } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text("Second address").font(.caption)
                                            Text(verbatim: other.origin).font(.callout.monospaced())
                                        }
                                    }.accessibilityIdentifier("chooseAlternate")
                                } else {
                                    Button("Add second address") { open(server, .add) }
                                        .accessibilityIdentifier("addAlternate")
                                }
                                Button("Rename profile") { edit(server) }
                                    .accessibilityIdentifier("renameProfile")
                                if server.alternate != nil {
                                    Button("Remove second address", role: .destructive) { detaching = server }
                                        .accessibilityIdentifier("removeAlternate")
                                }
                                Button(role: .destructive) { removal = server } label: {
                                    if server.alternate != nil { Text("Remove entire profile") }
                                    else { Text("Remove from this device") }
                                }.accessibilityIdentifier("removeProfile")
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Saved servers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("closeProfiles")
                }
            }
        }
        .sheet(item: $editing, onDismiss: {
            if lifecycle == .active { reload() }
        }) { server in
            ProfileRenameScreen(server: server, store: store)
        }
        .alert("Remove profile?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { server in
            Button("Remove", role: .destructive) {
                guard lifecycle == .active, servers?.contains(server) == true else { return }
                reload(deleting: server)
            }
            Button("Cancel", role: .cancel) {}
        } message: { server in
            if let other = server.alternate {
                Text(verbatim: [server.name, server.origin, other.origin, "",
                    String(localized: "Both addresses and their local keys will be removed. Revoke the API keys separately in Unraid.")]
                    .joined(separator: "\n"))
            } else {
                Text(verbatim: server.name + "\n" + server.origin + "\n\n" +
                     String(localized: "The local profile and key will be removed. Revoke the API key separately in Unraid."))
            }
        }
        .alert("Remove second address?", isPresented: Binding(get: { detaching != nil }, set: { if !$0 { detaching = nil } }),
               presenting: detaching) { server in
            Button("Remove", role: .destructive) {
                guard lifecycle == .active, servers?.contains(server) == true else { return }
                reload(detaching: server)
            }
            Button("Cancel", role: .cancel) {}
        } message: { server in
            Text(verbatim: [server.name, server.alternate?.origin ?? "", "",
                String(localized: "Only the second address and its local key will be removed. The primary address stays available.")]
                .joined(separator: "\n"))
        }
        .task(id: operation.id) { [job = operation] in
            do {
                try Task.checkCancellation()
                guard job == operation, lifecycle == .active else { return }
                if let server = job.deleting { try await store.removeProfile(server) }
                if let server = job.detaching { _ = try await store.changeAlternate(server, .detach) }
                let result = try await store.profiles()
                guard !Task.isCancelled, job == operation else { return }
                servers = result
            } catch {
                guard !Task.isCancelled, job == operation else { return }
                issue = .from(error)
            }
        }
        .coveredWhenInactive()
        .onChange(of: lifecycle) { _, state in
            if state == .background { editing = nil; removal = nil; detaching = nil; servers = nil; dismiss() }
        }
    }

    private func edit(_ server: SavedServer) {
        guard lifecycle == .active, editing == nil, servers?.contains(server) == true else { return }
        editing = server
    }

    private func open(_ server: SavedServer, _ choice: Choice) {
        guard lifecycle == .active, servers?.contains(server) == true else { return }
        choose(server, choice)
        dismiss()
    }

    private func reload(deleting server: SavedServer? = nil, detaching: SavedServer? = nil) {
        issue = nil
        servers = nil
        operation = Operation(deleting: server, detaching: detaching)
    }
}

extension ProfileIssue {
    var message: LocalizedStringKey {
        switch self {
        case .locked: "Keychain is locked. Unlock the device and try again."
        case .unavailable: "Keychain could not complete this operation. Check your saved servers."
        case .changed: "This profile changed or is no longer available. Open the saved list again."
        case .name: "Use a profile name of 1–50 characters without control characters or keys."
        case .duplicate: "This profile name is already in use."
        }
    }
}
