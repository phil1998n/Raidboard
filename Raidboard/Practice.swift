// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// Deliberately separate from Overview and the reader. These are fictional switches only.
struct Practice {
    enum Target: String, CaseIterable {
        case container, vm
        var name: String { self == .container ? "immich" : "Windows 11" }
    }

    struct Confirmation: Equatable {
        fileprivate let id = UUID()
        let target: Target
        let wasRunning: Bool
    }

    private(set) var pending: Confirmation?
    private var running: Set<Target> = [.container]

    func isRunning(_ target: Target) -> Bool { running.contains(target) }

    @discardableResult
    mutating func begin(_ target: Target, profile: DemoProfile) -> Confirmation? {
        cancel()
        guard profile == .tower else { return nil }
        let next = Confirmation(target: target, wasRunning: isRunning(target))
        pending = next
        return next
    }

    mutating func cancel() { pending = nil }

    @discardableResult
    mutating func confirm(_ token: Confirmation, profile: DemoProfile) -> Bool {
        guard token == pending else { return false }
        cancel()
        guard profile == .tower, token.wasRunning == isRunning(token.target) else { return false }
        if token.wasRunning { running.remove(token.target) }
        else { running.insert(token.target) }
        return true
    }
}
