// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

/// Owns the timer and the current operation for one explicitly enabled session.
@MainActor @Observable
final class ServerUpdates {
    let id = UUID()
    private(set) var busy = false
    private let startedAt = ContinuousClock.now
    private let profile: SavedServer
    private let alternate: Bool
    private let endpoint: ServerEndpoint
    private let store: any ProfileStorage
    private let watch: ServerPathWatch
    private let probe: ServerAccess.Probe
    private weak var owner: ServerAccess?
    private(set) var plan: ServerPollPlan
    private(set) var checkingArea = false
    private(set) var area: DashboardArea
    private(set) var cpuHistory: [Double] = []
    private var failures = 0
    @ObservationIgnored private var certificate: ServerCertificate?
    /// One pass has ended, with or without an answer from the server.
    private(set) var settled = false
    private var queued = false

    /// Continue the CPU chart after a short interruption of the same server.
    func continueHistory(_ values: [Double]) {
        if cpuHistory.isEmpty { cpuHistory = Array(values.suffix(12)) }
    }

    func dismissOutcome() { outcome = nil }

    struct Approval: Identifiable {
        let id = UUID()
        let action: ServerAction
        let server: String
        var impact: StopImpact? = nil
    }
    private var preparing: ServerAction?
    enum Outcome { case completed, changed, uncertain }

    private(set) var confirmation: Approval?
    private(set) var outcome: Outcome?
    private(set) var executing = false
    private(set) var checkedAt: Date?
    @ObservationIgnored private var command: Task<Void, Never>?
    private var commandID: UUID?
    private var dispatched = false
    private var unsent: [ServerAction] = []

    func revalidate(_ value: Overview?) {
        if let ticket = confirmation, value.map(ticket.action.allowed) != true ||
            (ticket.impact != nil && value.map(StopImpact.init) != ticket.impact) {
            dismissConfirmation()
        }
        // Once invalidated, an in-flight preflight cannot become valid again
        // just because a later poll has restored the same values.
        if unsent.contains(where: { value.map($0.allowed) != true }) {
            command?.cancel()
            unsent = []
        }
    }
    var profileID: UUID { profile.id }

    private struct Sample {
        let item: Overview.Service
        let stats: DockerStats
        let received: ContinuousClock.Instant
    }
    private var samples: [String: Sample] = [:]
    private var silence = StatsSilence()
    /// The server accepts the question for CPU and RAM but sends nothing.
    var statsSilent: Bool { silence.silent }
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    private var streamID: UUID?

    private func cancelCommand() {
        stopStats()
        preparing = nil
        confirmation = nil
        command?.cancel()
        unsent = []
        command = nil
        commandID = nil
        executing = false
        outcome = nil
    }

    private var scheduled = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?

    init(owner: ServerAccess, profile: SavedServer, alternate: Bool, endpoint: ServerEndpoint,
         watch: ServerPathWatch, plan: ServerPollPlan, area: DashboardArea, probe: @escaping ServerAccess.Probe) {
        self.plan = plan
        self.area = area
        self.owner = owner
        self.store = owner.store
        self.profile = profile
        self.alternate = alternate
        self.endpoint = endpoint
        self.watch = watch
        self.probe = probe
    }

    private var elapsed: Duration { startedAt.duration(to: .now) }

    func start() -> Task<Void, Never>? {
        schedule(after: .zero, forced: false)
    }

    func show(_ area: DashboardArea) -> Task<Void, Never>? {
        guard owner != nil, self.area != area else { return nil }
        if executing && dispatched && commandID != nil {
            // The server might already be applying this step. Discard the
            // rest of a batch but retain the lock across quick tab changes.
            stopStats()
            unsent = []
        } else {
            cancelCommand()
        }
        self.area = area
        // All tabs are read together. The pass that runs or comes next goes on.
        if owner?.automaticEnrollment == true, plan.confirmed(area) != nil {
            plan = plan.showing(area)
            owner?.showUpdate(id, stale: failures > 0 || plan.stale)
            if let certificate { updateStats(certificate) }
            return nil
        }
        checkingArea = true
        queued = false
        let previous = task
        previous?.cancel()
        return schedule(after: .zero, forced: false, waitingFor: previous)
    }

    func stop() {
        cancelCommand()
        owner = nil
        task?.cancel()
        task = nil
        plan = ServerPollPlan()
        certificate = nil
        queued = false
        busy = false
    }

    @discardableResult
    func request() -> Task<Void, Never>? {
        guard owner != nil else { return nil }
        if busy {
            queued = true
            return task
        }
        task?.cancel()
        return schedule(after: .zero, forced: true)
    }

    @discardableResult
    private func schedule(after delay: Duration, forced: Bool, waitingFor previous: Task<Void, Never>? = nil) -> Task<Void, Never>? {
        busy = delay == .zero
        let ticket = UUID()
        scheduled = ticket
        task = Task { [weak self] in
            defer {
                // A manual refresh can replace a sleeping task. Only the current
                // task may close the session when cancelled by its caller.
                if Task.isCancelled, let self, self.scheduled == ticket {
                    self.owner?.stopUpdates(self.id)
                }
            }
            // Wait for the superseded pass to exit before opening a new channel.
            await previous?.value
            if delay > .zero {
                do { try await Task.sleep(for: delay) }
                catch { return }
            }
            guard !Task.isCancelled, let self, self.owner != nil else { return }
            self.busy = true
            await self.perform(forced: forced)
        }
        return task
    }

    private func perform(forced: Bool) async {
        let batch = ServerBatch(previous: plan, now: elapsed, forced: forced, area: area,
                                counters: owner?.automaticEnrollment == true)
        let delay: Duration
        do {
            let (value, certificate) = try await read(batch)
            try Task.checkCancellation()
            try watch.requireCurrent()
            guard let owner, owner.updatesID == id else { return }
            if owner.automaticEnrollment || area == .overview, let date = batch.plan.systemCaptured,
               date != plan.systemCaptured, let cpu = value.cpu {
                cpuHistory = Array((cpuHistory + [cpu]).suffix(12))
            }
            // The tab can have changed during this pass.
            plan = batch.plan.showing(area)
            self.certificate = certificate
            failures = 0
            checkingArea = false
            owner.acceptUpdate(id, value: value, stale: plan.stale)
            updateStats(certificate)
            if forced, let requested = preparing {
                preparing = nil
                executing = false
                if ready(for: requested) {
                    let impact = value.state == "STARTED" ? StopImpact(value) : nil
                    confirmation = Approval(action: requested, server: value.name, impact: impact)
                } else { outcome = .changed }
            }
            delay = max(.seconds(1), plan.wait(from: elapsed))
        } catch {
            guard !Task.isCancelled, let owner, owner.updatesID == id else { return }
            guard error as? ReadFailure == .unavailable, watch.valid, !batch.checkedPermissions else {
                await store.discardReading(for: profile, alternate: alternate, after: error)
                if !Task.isCancelled { owner.failUpdate(id, error: watch.valid ? error : ReadFailure.connectionLost) }
                return
            }
            // The profile can change even if the probe never returned a channel.
            do {
                guard try await store.profiles().contains(profile) else { throw ProfileIssue.changed }
                try Task.checkCancellation()
                try watch.requireCurrent()
            } catch {
                if !Task.isCancelled { owner.failUpdate(id, error: error) }
                return
            }
            failures = min(5, failures + 1)
            checkingArea = false
            plan.interruptTraffic()
            stopStats()
            if preparing != nil { preparing = nil; executing = false; outcome = .changed }
            owner.acceptUpdate(id, value: nil, stale: true)
            delay = ServerPollPlan.interval(5, failures: failures)
        }
        settled = true
        let manual = queued
        queued = false
        schedule(after: manual ? .zero : delay, forced: manual)
    }

    private func read(_ batch: ServerBatch) async throws -> (Overview, ServerCertificate) {
        try watch.requireCurrent()
        guard try await store.profiles().contains(profile) else { throw ProfileIssue.changed }
        try Task.checkCancellation()
        try watch.requireCurrent()
        let channel = try await profile.verifiedChannel(for: endpoint, alternate: alternate, watch: watch, probe: probe)
        guard try await store.profiles().contains(profile) else { throw ProfileIssue.changed }
        try Task.checkCancellation()
        try watch.requireCurrent()
        guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
        let key = alternate ? try await store.alternateSecret(for: profile) : try await store.secret(for: profile)
        try Task.checkCancellation()
        let reader = try ServerReader(endpoint: endpoint, key: key, expected: profile.identity, batch: batch) {
            [watch] request in
            try Task.checkCancellation()
            try watch.requireCurrent()
            guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
            let reply = try await channel.transfer(request)
            try watch.requireCurrent()
            return reply
        }
        let snapshot = try await reader.snapshot()
        guard try await store.profiles().contains(profile) else { throw ProfileIssue.changed }
        guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
        try watch.requireCurrent()
        try await snapshot.remember(in: store, server: profile, alternate: alternate, watch: watch, plan: batch.plan)
        return (snapshot.value, channel.certificate)
    }
}

extension ServerUpdates {
    var viewOnly: Bool { UserDefaults.standard.bool(forKey: "server.viewOnly") }

    func ready(for action: ServerAction) -> Bool {
        if action.area == .notifications {
            guard [.overview, .manage].contains(area), owner?.navigation[area].first == .alerts,
                  !plan.failed(.notifications(archived: false)) else { return false }
        } else if area != action.tab, !(area == .overview && action.special) { return false }
        guard !viewOnly, !checkingArea, watch.valid,
              let owner, owner.admin == nil, owner.updatesID == id, owner.canUpdate, !owner.stale,
              owner.detail == nil, let value = owner.value, action.allowed(in: value) else { return false }
        return true
    }

    func dismissConfirmation() { confirmation = nil }

    @discardableResult
    func propose(_ action: ServerAction) -> Task<Void, Never>? {
        guard !executing, confirmation == nil, ready(for: action), let value = owner?.value else { return nil }
        outcome = nil
        if action.special {
            preparing = action
            executing = true
            return request()
        }
        if action.needsConfirmation {
            confirmation = Approval(action: action, server: value.name)
            return nil
        }
        return begin(action, previous: value)
    }

    @discardableResult
    func confirm(_ ticket: Approval) -> Task<Void, Never>? {
        guard !ticket.action.special else { return nil }
        return approve(ticket, password: "")
    }

    @discardableResult
    func confirmArray(_ ticket: Approval, slid: Bool, password: String = "") -> Task<Void, Never>? {
        guard case .array(let kind, let target) = ticket.action, kind.special, ArrayAction.validPassword(password),
              (kind == .stop && slid && password.isEmpty && ticket.impact != nil) ||
                (kind == .start && !slid && (password.isEmpty || target.encrypted)) else { return nil }
        return approve(ticket, password: password)
    }

    private func approve(_ ticket: Approval, password: String) -> Task<Void, Never>? {
        guard let approval = confirmation, approval.id == ticket.id else { return nil }
        confirmation = nil
        guard !executing, ready(for: approval.action), let value = owner?.value else {
            outcome = .changed
            return nil
        }
        return begin(approval.action, previous: value, password: password)
    }

    private func begin(_ action: ServerAction, previous: Overview, password: String = "") -> Task<Void, Never> {
        executing = true
        dispatched = false
        unsent = action.steps
        let token = UUID()
        commandID = token
        let job = Task { [weak self] in
            guard let self else { return }
            do {
                for step in action.steps {
                    try await deliver(step, previous: previous, token: token, password: password)
                }
                try Task.checkCancellation()
                guard commandID == token else { return }
                outcome = .completed
                if case .checkForUpdates = action { checkedAt = Date() }
            } catch {
                guard commandID == token else { return }
                outcome = dispatched ? .uncertain : .changed
            }
            guard commandID == token else { return }
            unsent = []
            // Hold the single-flight lock through both reads. Never repeat a
            // mutation, including when a server may have applied a lost reply.
            let due = ContinuousClock.now.advanced(by: .seconds(2))
            await refreshAfterCommand(token)
            try? await Task.sleep(until: due, clock: .continuous)
            await refreshAfterCommand(token)
            guard commandID == token else { return }
            executing = false
            commandID = nil
            command = nil
        }
        command = job
        return job
    }

    private func refreshAfterCommand(_ token: UUID) async {
        // request() can return an earlier pass while it queues the forced
        // read. Wait for that read as well, even after the two-second mark.
        guard commandID == token else { return }
        await request()?.value
        while commandID == token, busy, let pass = task { await pass.value }
    }

    private func requireCurrent(_ token: UUID, _ action: ServerAction) async throws {
        try Task.checkCancellation()
        guard commandID == token, ready(for: action), try await store.profiles().contains(profile),
              commandID == token, ready(for: action) else { throw ProfileIssue.changed }
        try Task.checkCancellation()
        try watch.requireCurrent()
    }

    private func deliver(_ step: ServerAction, previous: Overview, token: UUID, password: String) async throws {
        try await requireCurrent(token, step)
        let channel = try await profile.verifiedChannel(for: endpoint, alternate: alternate, watch: watch, probe: probe)
        try await requireCurrent(token, step)
        let secret = alternate ? try await store.alternateSecret(for: profile) : try await store.secret(for: profile)
        let reader = try ServerReader(endpoint: endpoint, key: secret, expected: profile.identity) { [self] request in
            try await requireCurrent(token, step)
            guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
            return try await channel.transfer(request)
        }
        try await reader.execute(step, previous: previous, password: password) { [self] request in
            try await dispatch(request, on: channel, token: token, step: step)
        }
    }

    private func dispatch(_ request: URLRequest, on channel: VerifiedServer,
                          token: UUID, step: ServerAction) async throws -> ServerReply {
        try await requireCurrent(token, step)
        guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
        guard !unsent.isEmpty else { throw CancellationError() }
        unsent.removeFirst()
        dispatched = true
        let reply = try await channel.transfer(request)
        try await requireCurrent(token, step)
        return reply
    }
}

extension ServerUpdates {
    private func stopStats() {
        streamTask?.cancel()
        streamTask = nil
        streamID = nil
        samples.removeAll()
        silence.paused()
    }

    private var runningContainers: [Overview.Service]? {
        guard owner?.automaticEnrollment == true, area == .containers, !checkingArea,
              watch.valid, owner?.stale == false, let value = owner?.value,
              value.canReadContainers, value.dockerAvailable, value.containers.contains(where: \.running)
        else { return nil }
        return value.containers
    }

    func stats(for item: Overview.Service) -> DockerStats? {
        guard item.running, let sample = samples[item.id], sample.received.duration(to: .now) < .seconds(15),
              sample.item.sameTarget(as: item) else { return nil }
        return sample.stats
    }

    private func updateStats(_ certificate: ServerCertificate) {
        guard let rows = runningContainers else { stopStats(); return }
        samples = samples.filter { _, sample in
            rows.contains(where: sample.item.sameTarget) && sample.received.duration(to: .now) < .seconds(15)
        }
        silence.waiting()
        guard streamTask == nil else { return }
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorTools.enabled { silence.waiting(.now + .seconds(12)) }
        guard !SimulatorServer.enabled, endpoint.url.host?.hasSuffix(".invalid") == false else { return }
        #endif
        let token = UUID()
        streamID = token
        streamTask = Task { [weak self, watch] in
            defer { if let self, self.streamID == token { self.streamTask = nil; self.streamID = nil } }
            do {
                let stream = try DockerStream(certificate: certificate, watch: watch)
                try await stream.listen { [weak self] in
                    guard let self else { throw CancellationError() }
                    return try await self.statsKey(token, certificate)
                } report: { [weak self] sample in
                    guard let self else { throw CancellationError() }
                    try await self.accept(sample, token: token)
                }
            } catch {
                // Older servers can lack this optional subscription. The next
                // successful inventory read may open another one.
            }
        }
    }

    private func statsKey(_ token: UUID, _ certificate: ServerCertificate) async throws -> Data {
        guard streamID == token, runningContainers != nil, profile.matches(certificate, alternate: alternate) else {
            throw ReadFailure.identity
        }
        let bytes = alternate ? try await store.alternateSecret(for: profile) : try await store.secret(for: profile)
        guard streamID == token, runningContainers != nil else { throw CancellationError() }
        return bytes
    }

    private func accept(_ stats: DockerStats, token: UUID) throws {
        guard streamID == token, let rows = runningContainers else { throw CancellationError() }
        guard let id = stats.target(in: rows), let row = rows.first(where: { $0.id == id }) else { return }
        samples[id] = Sample(item: row, stats: stats, received: .now)
        silence.heard()
    }
}
