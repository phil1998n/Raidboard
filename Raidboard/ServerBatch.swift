// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import os

extension ServerQuery {
    // The first user-initiated read and the explicit refresh include all sections.
    // Automatic updates cover the current tab and the details reachable inside it.
    func needed(in area: DashboardArea?) -> Bool {
        if case .containerLogs = self { return false }
        guard self != .parityHistory, self != .containerSizes else { return false }
        guard let area else { return true }
        switch self {
        case .identity, .me: return true
        case .parityHistory, .containerSizes, .containerLogs: return false
        case .system, .temperatures: return area == .overview
        case .array: return area == .overview || area == .storage || area == .manage
        case .containers, .containersBasic: return area == .containers
        case .vms: return area == .machines
        case .shares: return area == .storage || area == .manage
        case .network, .ups, .notifications: return area == .overview || area == .manage
        }
    }

    // The certificate, identity and read grants are checked for every batch.
    // These are also checked when only one optional section is due.
    var interval: Int? {
        switch self {
        case .identity, .me, .parityHistory, .containerSizes, .containerLogs: nil
        case .system: 5
        case .array, .containers, .containersBasic, .vms, .network: 10
        case .temperatures: 15
        case .ups, .notifications(archived: false): 30
        case .shares, .notifications(archived: true): 60
        }
    }
}

/// One in-memory schedule per foreground session. Never store requests, keys,
/// transports, raw response bodies or permission grants in the schedule.
struct ServerPollPlan: Sendable {
    fileprivate struct Entry: Sendable {
        let value: (any Sendable)?
        let problem: ReadFailure?
        let failures: Int
        let next: Duration
        let captured: Date?
    }

    fileprivate struct Traffic: Sendable {
        let endpoint: ServerEndpoint
        let identity: ServerReader.ServerIdentity
        let time: Duration
        let sample: NetworkReply.Sample
    }

    fileprivate var area: DashboardArea?
    fileprivate var counters = false

    fileprivate func needs(_ query: ServerQuery) -> Bool {
        // The connected app keeps every tab current, so that opening one needs no wait.
        query.needed(in: counters ? nil : area)
    }

    /// The same readings, judged for another tab.
    func showing(_ area: DashboardArea) -> Self {
        var plan = self
        plan.area = area
        return plan
    }

    var systemCaptured: Date? { entries[.system]?.captured }
    fileprivate var traffic: Traffic?
    fileprivate var entries: [ServerQuery: Entry] = [:]

    mutating func interruptTraffic() {
        traffic = nil
        entries[.network] = nil
    }

    // Denials and skipped queries never inherit archived values. Only
    // transient failures for a query allowed in this pass have a retry.
    var retrying: Set<ServerQuery> {
        Set(entries.compactMap { query, entry in
            if case .notifications = query { return nil }
            return entry.failures > 0 ? query : nil
        })
    }

    var oldestReading: Date? {
        entries.compactMap { query, entry -> Date? in
            if case .notifications = query { return nil }
            return entry.captured
        }.min()
    }

    /// Like Android, each section fails on its own. Only the readings that
    /// make up the visible tab mark the whole tab as out of date. A server
    /// without a UPS or VM service must not cast doubt on a live CPU value.
    private var leading: Set<ServerQuery> {
        switch area {
        case .overview: [.system, .array]
        case .storage, .manage: [.array]
        case .containers: [.containers, .containersBasic]
        case .machines: [.vms]
        case nil: [.system, .array]
        }
    }
    var stale: Bool { leading.contains(where: failed) }

    func failed(_ query: ServerQuery) -> Bool { (entries[query]?.failures ?? 0) > 0 }

    /// The last confirmed time of a section that currently fails.
    func outdated(_ query: ServerQuery) -> Date? { failed(query) ? entries[query]?.captured : nil }

    /// When the readings that lead a tab were last confirmed.
    func confirmed(_ area: DashboardArea) -> Date? {
        showing(area).leading.compactMap { entries[$0]?.captured }.min()
    }
    var arrayFresh: Bool { entries[.array]?.failures == 0 }
    var suspended: Bool { entries.keys.contains { !needs($0) } }

    // Preserve the last decoded sections for rendering, never a timer or
    // throughput baseline from a previous automatic refresh session.
    func restarting() -> Self {
        var seed = ServerPollPlan()
        seed.entries = entries.mapValues {
            Entry(value: $0.value, problem: $0.problem, failures: $0.failures, next: .zero, captured: $0.captured)
        }
        return seed
    }

    func wait(from now: Duration) -> Duration {
        let next = entries.compactMap { query, entry in
            needs(query) ? entry.next : nil
        }.min() ?? now + .seconds(60)
        return max(.zero, next - now)
    }

    static func interval(_ seconds: Int, failures: Int) -> Duration {
        .seconds(min(max(60, seconds), seconds << min(5, failures)))
    }
}

/// Each pass starts empty. Only sections still allowed by this pass's Me
/// response can carry a previous value into the next pass.
final class ServerBatch: Sendable {
    private let partial = OSAllocatedUnfairLock(initialState: Set<ServerQuery>())

    func markPartial(_ query: ServerQuery) {
        partial.withLock { _ = $0.insert(query) }
    }

    private let permissions = OSAllocatedUnfairLock(initialState: false)
    var checkedPermissions: Bool { permissions.withLock { $0 } }
    private let previous: ServerPollPlan
    private let now: Duration
    private let forced: Bool
    private let area: DashboardArea?
    private let building: OSAllocatedUnfairLock<ServerPollPlan>

    init(previous: ServerPollPlan = ServerPollPlan(), now: Duration, forced: Bool = false,
         area: DashboardArea? = nil, counters: Bool = false) {
        self.area = area
        self.building = OSAllocatedUnfairLock(initialState: ServerPollPlan(area: area, counters: counters))
        self.previous = previous
        self.now = now
        self.forced = forced
    }

    var plan: ServerPollPlan { building.withLock { $0 } }

    private func reuse(_ query: ServerQuery, _ entry: ServerPollPlan.Entry) -> Bool {
        guard !forced else { return false }
        if !plan.needs(query) { return true }
        // A newly visible section needs a fresh result, even during backoff.
        return previous.needs(query) && now < entry.next
    }

    // Only the owning ServerUpdates can carry this plan to another verified pass.
    // Reusing a section for a faster system tick is not a new network measurement.
    func readings(_ reply: NetworkReply, endpoint: ServerEndpoint,
                  identity: ServerReader.ServerIdentity) throws -> [InterfaceReading] {
        guard plan.needs(.network), plan.entries[.network]?.problem == nil else {
            return try reply.sample().rows
        }
        let prior = previous.traffic.flatMap { old in
            old.endpoint == endpoint && old.identity == identity && now >= old.time &&
                now - old.time <= .seconds(60) ? old : nil
        }
        if let entry = previous.entries[.network], reuse(.network, entry) {
            guard let prior else { throw ReadFailure.invalid }
            building.withLock { $0.traffic = prior }
            return prior.sample.rows
        }
        let sample = try reply.sample(after: prior?.sample)
        building.withLock { $0.traffic = .init(endpoint: endpoint, identity: identity, time: now, sample: sample) }
        return sample.rows
    }

    func load<T: Sendable>(_ query: ServerQuery, fetch: @Sendable () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        guard let seconds = query.interval else {
            let value = try await fetch()
            if query == .me { permissions.withLock { $0 = true } }
            return value
        }
        let old = previous.entries[query]
        if let old, reuse(query, old) {
            building.withLock { $0.entries[query] = old }
            if let value = old.value as? T { return value }
            throw old.problem ?? ReadFailure.invalid
        }
        // The current grant can be new. A hidden section with no prior value
        // stays unavailable until a visible or explicit request needs it.
        guard forced || plan.needs(query) else { throw ReadFailure.unavailable }
        do {
            let value = try await fetch()
            try Task.checkCancellation()
            if partial.withLock({ $0.contains(query) }) {
                // Use the displayable fields, but never report this as a fresh
                // observation or use it as a new baseline for rates or actions.
                let failures = min(5, (old?.failures ?? 0) + 1)
                let next = now + ServerPollPlan.interval(seconds, failures: failures)
                building.withLock {
                    $0.entries[query] = .init(value: value, problem: .partial, failures: failures,
                                              next: next, captured: old?.captured)
                }
            } else {
                building.withLock {
                    $0.entries[query] = .init(value: value, problem: nil, failures: 0, next: now + .seconds(seconds), captured: Date())
                }
            }
            return value
        } catch let reason as ReadFailure {
            switch reason {
            case .unavailable, .invalid, .partial:
                let failures = min(5, (old?.failures ?? 0) + 1)
                let next = now + ServerPollPlan.interval(seconds, failures: failures)
                let value = old?.value as? T
                building.withLock {
                    $0.entries[query] = .init(value: value, problem: reason, failures: failures, next: next, captured: old?.captured)
                }
                if let value { return value }
            case .unsupported:
                // Keep the basic container query on its own cadence after a schema fallback.
                building.withLock {
                    $0.entries[query] = .init(value: nil, problem: reason, failures: 0, next: now + .seconds(seconds), captured: nil)
                }
            case .denied:
                // A denial for either list invalidates both lists, including
                // an unread response obtained earlier in this same pass.
                if case .notifications = query {
                    building.withLock {
                        $0.entries[.notifications(archived: false)] = nil
                        $0.entries[.notifications(archived: true)] = nil
                    }
                }
            default: break
            }
            throw reason
        }
    }
}
