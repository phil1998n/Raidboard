// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

struct ContainerOrder {
    private(set) var ids: [String] = []

    private var measured = false

    mutating func record(_ rows: [Overview.Service], readings: [String: Double]) {
        let complete = !readings.isEmpty && rows.allSatisfy { !$0.running || readings[$0.id] != nil }
        guard measured != complete || Set(ids) != Set(rows.map(\.id)) else { return }
        measured = complete
        // Input is already alphabetical. Stable sorting preserves ties and
        // freezing the result avoids moving controls as samples arrive.
        ids = complete ? rows.sorted {
            (readings[$0.id] ?? -1) > (readings[$1.id] ?? -1)
        }.map(\.id) : rows.map(\.id)
    }

    func apply(_ rows: [Overview.Service]) -> [Overview.Service] {
        let rank = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return rows.sorted { (rank[$0.id] ?? ids.count) < (rank[$1.id] ?? ids.count) }
    }
}

struct ContainerCatalog {
    enum Filter: CaseIterable, Identifiable {
        case all, running, stopped, updates
        var id: Self { self }

        var label: String {
            switch self {
            case .all: String(localized: "All")
            case .running: String(localized: "Running")
            case .stopped: String(localized: "Stopped")
            case .updates: String(localized: "With update")
            }
        }
    }

    let pinned, running, stopped, updates: [Overview.Service]
    let searching: Bool
    var empty: Bool { pinned.isEmpty && running.isEmpty && stopped.isEmpty }

    init(_ services: [Overview.Service], pins: Set<String>, query: String, filter: Filter) {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searching = !term.isEmpty
        updates = services.filter(\.update)
        let shown = services.filter { service in
            guard term.isEmpty || service.name.localizedCaseInsensitiveContains(term) else { return false }
            switch filter {
            case .all: return true
            case .running: return service.inRunningGroup
            case .stopped: return !service.inRunningGroup
            case .updates: return service.update
            }
        }.sorted { lhs, rhs in
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
        pinned = shown.filter { pins.contains($0.id) }
        let remaining = shown.filter { !pins.contains($0.id) }
        running = remaining.filter(\.inRunningGroup)
        stopped = remaining.filter { !$0.inRunningGroup }
    }
}

private extension Overview.Service {
    var inRunningGroup: Bool { running || state == .paused }
}

/// Local, disposable practice state. No server operations or persistent changes.
struct ContainerUpdates {
    struct Scope: Equatable {
        let session, revision: UUID
        let services: [Overview.Service]
    }

    enum Action: Equatable {
        case check, all, one(String)
    }

    struct Job: Identifiable, Equatable {
        let id = UUID()
        let scope: Scope
        let action: Action
        let targets: [Overview.Service]
    }

    private(set) var job: Job?
    private(set) var running = false
    private(set) var applied = Set<String>()
    private(set) var checked = false

    func display(_ item: Overview.Service) -> Overview.Service {
        guard applied.contains(item.id) else { return item }
        var copy = item
        copy.update = false
        return copy
    }

    mutating func begin(_ action: Action, from source: Scope, current: Scope?) {
        guard job == nil, source == current, !source.services.isEmpty else { return }
        let available = source.services.filter { $0.update && !applied.contains($0.id) }
        let targets: [Overview.Service] = switch action {
        case .check: []
        case .all: available
        case .one(let id): available.filter { $0.id == id }
        }
        guard action == .check || !targets.isEmpty else { return }
        job = Job(scope: source, action: action, targets: targets)
        running = action == .check
    }

    mutating func confirm(_ token: Job, current: Scope?) {
        guard job == token, !running else { return }
        guard token.scope == current else { cancel(token); return }
        running = true
    }

    mutating func cancel(_ token: Job) {
        guard job == token else { return }
        job = nil
        running = false
    }

    mutating func finish(_ token: Job, current: Scope?) {
        guard job == token, running else { return }
        cancel(token)
        guard token.scope == current, !Task.isCancelled else { return }
        if token.action == .check { checked = true }
        else { applied.formUnion(token.targets.map(\.id)) }
    }
}
