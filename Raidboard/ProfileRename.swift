// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

/// An editor belongs to one immutable profile revision, including both endpoints.
@MainActor @Observable
final class ProfileRename {
    let server: SavedServer
    var text: String {
        didSet { if issue != .changed { issue = nil } }
    }
    private(set) var issue: ProfileIssue?
    private(set) var saved: SavedServer?
    private(set) var busy = false
    private var closed = false
    @ObservationIgnored private var pending: Task<Void, Never>?

    init(server: SavedServer) {
        self.server = server
        text = server.name
    }

    var proposed: String? { try? SavedServer.checkedName(text) }
    var canSave: Bool {
        guard !closed, !busy, issue != .changed, issue != .duplicate, saved == nil,
              let proposed else { return false }
        return proposed != server.name
    }

    func cancel() {
        closed = true
        pending?.cancel()
        pending = nil
        busy = false
        text = ""
        issue = nil
    }

    @discardableResult
    func submit(to store: any ProfileStorage) -> Task<Void, Never>? {
        guard canSave, let proposed else { return nil }
        busy = true
        issue = nil
        pending = Task {
            defer { pending = nil; busy = false }
            do {
                try Task.checkCancellation()
                let result = try await store.rename(server, to: proposed)
                guard !Task.isCancelled, !closed else { return }
                guard result.id == server.id, result.revision != server.revision, result.name == proposed else {
                    throw ProfileIssue.changed
                }
                saved = result
            } catch {
                guard !Task.isCancelled, !closed else { return }
                let problem = ProfileIssue.from(error)
                if problem == .name { text = "" }
                issue = problem
            }
        }
        return pending
    }
}
