// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Observation

/// Keep scheduling and delivery injectable. Tests use isolated defaults, synthetic
/// profiles and an in-memory receiver instead of the phone's notification settings.
@MainActor
struct WarningServices {
    var profiles: @MainActor () async throws -> [SavedServer]
    var read: @Sendable (SavedServer) async throws -> [Notice]
    var permission: @MainActor (_ ask: Bool) async -> Bool?
    var send: @MainActor (_ server: SavedServer?) async throws -> Void
    var clear: @MainActor (UUID) -> Void
    var schedule: @MainActor (_ enabled: Bool) async -> Bool
    var access: (@MainActor (SavedServer, Bool) async throws -> Void)? = nil
}

@MainActor @Observable
final class WarningMonitor: ServerChecks {
    private static let key = "raidboard.warningChecks.v1"
    private let defaults: UserDefaults
    private let services: WarningServices
    private(set) var records: [UUID: WarningRecord]
    private(set) var allowed: Bool?
    private(set) var tested: Bool?
    private(set) var schedulingFailed = false
    @ObservationIgnored private var active = [UUID: Task<Void, Never>]()
    @ObservationIgnored private var generations = [UUID: UUID]()
    @ObservationIgnored private var requesting: Task<Bool?, Never>?
    @ObservationIgnored private var permissionVersion = UUID()
    @ObservationIgnored private var testing = false
    @ObservationIgnored private var running = false
    @ObservationIgnored private var scheduling: Task<Void, Never>?
    @ObservationIgnored private var changes = [UUID: Task<Void, Never>]()
    @ObservationIgnored private var changeIDs = [UUID: UUID]()
    private var changing = Set<UUID>()
    @ObservationIgnored private var epoch = UUID()
    private var scheduleError: Date?

    func stage(of server: UUID) -> CheckStage {
        if changing.contains(server) { return .waiting }
        guard let row = records[server] else { return .off }
        if let attempt = row.attempted, let reason = row.failure {
            return reason == .offline ? .unreachable(attempt) : .failed(attempt)
        }
        if let scheduleError { return .failed(scheduleError) }
        return row.lastSuccess.map(CheckStage.checked) ?? .waiting
    }

    /// The Keychain class is authoritative after an interruption between
    /// switching access and persisting the cursor. Never infer consent from defaults.
    func restore() async {
        let before = epoch
        guard services.access != nil, let enabled = try? await services.profiles(), before == epoch else { return }
        let known = records
        for (id, row) in known where !changing.contains(id) {
            if !enabled.contains(where: { $0.id == id && $0.revision == row.revision }) { forget(id) }
        }
        for server in enabled where !changing.contains(server.id) && records[server.id] == nil {
            records[server.id] = WarningRecord(server)
        }
        persist()
    }

    init(defaults: UserDefaults, services: WarningServices) {
        self.defaults = defaults
        self.services = services
        records = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([UUID: WarningRecord].self, from: $0)
        } ?? [:]
    }

    private func persist() {
        if records.isEmpty { defaults.removeObject(forKey: Self.key) }
        else if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: Self.key) }
    }

    func schedule() {
        let previous = scheduling
        scheduling = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            schedulingFailed = !(await services.schedule(!records.isEmpty))
            scheduleError = schedulingFailed ? Date() : nil
        }
    }

    @discardableResult
    private func permission(ask: Bool) async -> Bool? {
        if let requesting { return await requesting.value }
        let version = UUID()
        permissionVersion = version
        let request = Task { [services] in await services.permission(ask) }
        if ask { requesting = request }
        let answer = await request.value
        if permissionVersion == version {
            allowed = answer
            requesting = nil
        }
        return answer
    }

    func refresh() {
        Task {
            await permission(ask: false)
            await restore()
            if schedulingFailed { schedule() }
        }
    }

    func test() {
        guard !testing else { return }
        testing = true
        tested = nil
        Task {
            defer { testing = false }
            guard await permission(ask: true) == true else { tested = false; return }
            do { try await services.send(nil); tested = true }
            catch { tested = false }
        }
    }

    func watch(_ server: SavedServer, _ on: Bool) {
        let id = server.id
        epoch = UUID()
        if !changing.contains(id), on == (records[id]?.revision == server.revision) { return }
        cancel(id)
        guard let access = services.access else { apply(server, on); return }
        let previous = changes[id]
        let version = UUID()
        changeIDs[id] = version
        changing.insert(id)
        changes[id] = Task {
            await previous?.value
            guard changeIDs[id] == version else { return }
            defer {
                if changeIDs[id] == version {
                    epoch = UUID()
                    changing.remove(id)
                    changes[id] = nil
                    changeIDs[id] = nil
                }
            }
            do {
                try await access(server, on)
                guard changeIDs[id] == version else { return }
                apply(server, on)
            } catch {
                guard changeIDs[id] == version else { return }
                let enabled = (try? await services.profiles())?.contains(server) ?? (records[id] != nil)
                guard changeIDs[id] == version else { return }
                if enabled {
                    var row = records[id] ?? WarningRecord(server)
                    row.failure = .access
                    row.attempted = Date()
                    records[id] = row
                    persist()
                } else { forget(id) }
            }
        }
    }

    private func apply(_ server: SavedServer, _ on: Bool) {
        guard on else { forget(server.id); return }
        records[server.id] = WarningRecord(server)
        persist()
        schedule()
        start(server, ask: true)
    }

    private func cancel(_ id: UUID) {
        generations[id] = nil
        active.removeValue(forKey: id)?.cancel()
    }

    func forget(_ id: UUID) {
        epoch = UUID()
        changeIDs[id] = nil
        changes[id] = nil
        changing.remove(id)
        cancel(id)
        records[id] = nil
        persist()
        services.clear(id)
        schedule()
    }

    @discardableResult
    private func start(_ server: SavedServer, ask: Bool) -> Task<Void, Never>? {
        let id = server.id
        guard active[id] == nil, records[id]?.revision == server.revision else { return nil }
        let version = UUID()
        generations[id] = version
        let task = Task {
            defer {
                if generations[id] == version { active[id] = nil; generations[id] = nil }
            }
            guard !Task.isCancelled else { return }
            let granted = await permission(ask: ask)
            guard !Task.isCancelled, generations[id] == version, var next = records[id] else { return }
            do {
                let read = services.read
                let rows = try await withReadDeadline(.seconds(10)) { try await read(server) }
                guard generations[id] == version, !Task.isCancelled else { return }
                let fresh = next.accept(rows, now: Date())
                records[id] = next
                persist()
                if fresh, granted == true {
                    do { try await services.send(server) }
                    catch {
                        guard generations[id] == version, !Task.isCancelled else { return }
                        next.failure = .access
                        records[id] = next
                        persist()
                    }
                    if records[id] == nil { services.clear(id) }
                }
            } catch {
                guard generations[id] == version, !Task.isCancelled else { return }
                next.attempted = Date()
                switch error {
                case ReadFailure.resolution, ReadFailure.unavailable, ReadFailure.connectionLost:
                    next.failure = .offline
                default: next.failure = .access
                }
                records[id] = next
                persist()
            }
        }
        active[id] = task
        return task
    }

    /// Oldest first so a slow server cannot starve the rest across short iOS windows.
    func run() async -> Bool {
        guard !running, !Task.isCancelled else { return false }
        guard !records.isEmpty else { return true }
        running = true
        defer { running = false }
        let deadline = ContinuousClock.now + .seconds(23)
        let requested = records
        let profiles: [SavedServer]
        do { profiles = try await services.profiles() }
        catch { return false }
        var success = true
        for (id, row) in requested.sorted(by: { ($0.value.attempted ?? .distantPast) < ($1.value.attempted ?? .distantPast) }) {
            guard !Task.isCancelled, ContinuousClock.now + .seconds(10) <= deadline else { return false }
            guard records[id] == row, active[id] == nil, !changing.contains(id) else { continue }
            guard let server = profiles.first(where: { $0.id == id && $0.revision == row.revision }) else {
                // A new binding needs a fresh opt-in. Never reuse a previous credential.
                forget(id)
                continue
            }
            guard let task = start(server, ask: false) else { continue }
            await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            if records[id]?.failure != nil { success = false }
        }
        return success && !Task.isCancelled
    }
}
