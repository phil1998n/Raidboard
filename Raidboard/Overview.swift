// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

struct Overview: Equatable, Sendable {
    let name, unraid: String
    let api: String?
    let sampleUptimeDays: Int?
    let cpu: Double?
    let memoryTotal, memoryAvailable: Int64?
    let cpuCelsius: Double?
    let canReadNetwork: Bool
    let linkMbps: Int?
    let power: PowerReport?
    var battery: Int? { power?.charge }
    let capacity, used, free: Int64
    let state, parityStatus: String
    let parityErrors: Int?
    let disks, pools, parities: [Disk]
    let shares: ReadSection<Share>
    let unread, archived: ReadSection<Notice>
    let containers, machines: [Service]
    let serviceFailure: ReadFailure?
    let canReadContainers, canReadVMs, canReadLogs: Bool
    let dockerAvailable, vmsAvailable: Bool
    var warnings: [Disk] {
        (disks + pools + parities).filter(\.warning).sorted { $0.urgency > $1.urgency }
    }

    func selectedDisk(_ id: String?) -> Disk? {
        if let id, let choice = disks.first(where: { $0.id == id }) { return choice }
        return disks.max { $0.urgency < $1.urgency }
    }

    fileprivate func sameStorage(as next: Overview) -> Bool {
        name == next.name && state == next.state && capacity == next.capacity &&
        used == next.used && free == next.free && disks == next.disks && pools == next.pools &&
        parities == next.parities && parityStatus == next.parityStatus &&
        parityErrors == next.parityErrors && shares == next.shares
    }

    struct Disk: Equatable, Identifiable, Sendable {
        let id, name: String
        let capacity, used, free, errors: Int64?
        let sleeping: Bool
        let celsius: Int?
        enum Problem: Equatable, Sendable {
            case deviceError, hot, readErrors, warm, caution
        }
        let problem: Problem?
        var warning: Bool { problem != nil }
        var severe: Bool { urgency >= 2 }
        fileprivate var urgency: Int {
            switch problem {
            case .deviceError, .hot: 3
            case .readErrors: 2
            case .warm, .caution: 1
            case nil: 0
            }
        }

        var fill: Double? {
            guard let capacity, capacity > 0, let used else { return nil }
            return Double(used) / Double(capacity)
        }

        init(_ raw: ArrayReply.Storage.Drive) throws {
            id = raw.id
            let displayName = raw.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            name = displayName.isEmpty ? id : displayName
            let mounted = (raw.fsSize?.value ?? 0) > 0
            capacity = try (mounted ? raw.fsSize : raw.size)?.fromKiB()
            used = mounted ? try raw.fsUsed?.fromKiB() : nil
            free = mounted ? try raw.fsFree?.fromKiB() : nil
            if let capacity {
                guard (used ?? 0) <= capacity, (free ?? 0) <= capacity - (used ?? 0) else { throw ReadFailure.invalid }
            }
            errors = raw.numErrors?.value
            sleeping = raw.isSpinning == false
            celsius = sleeping ? nil : raw.temp.flatMap { $0 > 0 ? $0 : nil }
            let failed = ["DISK_NP_MISSING", "DISK_WRONG", "DISK_DSBL", "DISK_NP_DSBL"].contains(raw.status)
            let caution = ["DISK_INVALID", "DISK_DSBL_NEW", "DISK_NEW"].contains(raw.status)
            if failed || (!caution && ["RED_ON", "RED_OFF"].contains(raw.color)) {
                problem = .deviceError
            } else if let celsius, let limit = raw.criticalTemperatureCelsius, limit > 0, celsius >= limit {
                problem = .hot
            } else if (errors ?? 0) > 0 {
                problem = .readErrors
            } else if let celsius, let limit = raw.warnTemperatureCelsius, limit > 0, celsius >= limit {
                problem = .warm
            } else if caution || ["YELLOW_ON", "YELLOW_BLINK"].contains(raw.color) {
                problem = .caution
            } else {
                problem = nil
            }
        }
    }

    static func validIDs(_ ids: [String]) -> Bool {
        !ids.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } && Set(ids).count == ids.count
    }

    struct Service: Equatable, Identifiable, Sendable {
        enum State { case running, stopped, paused, crashed, unknown }
        let id, name: String
        let state: State
        var update: Bool
        var image: String? = nil
        var ports: [String] = []
        var running: Bool { state == .running }
    }

    init(account: Account, info: Identity.Info, system: SystemReply.Metrics, storage: ArrayReply.Storage,
         cpuCelsius: Double?, extras: ServicesReply?, serviceFailure: ReadFailure?,
         supplement: Supplement) throws {
        shares = supplement.shares
        unread = supplement.unread
        archived = supplement.archived
        name = info.os.hostname
        unraid = info.versions.core.unraid
        api = info.versions.core.api
        sampleUptimeDays = system.sampleUptimeDays.flatMap { $0 > 0 ? $0 : nil }
        cpu = system.cpu?.percentTotal
        if let cpu, !(0...100).contains(cpu) { throw ReadFailure.invalid }
        if let memory = system.memory {
            guard memory.total.value > 0, memory.available.value <= memory.total.value,
                  (0...100).contains(memory.percentTotal) else { throw ReadFailure.invalid }
        }
        memoryTotal = system.memory?.total.value
        memoryAvailable = system.memory?.available.value
        self.cpuCelsius = cpuCelsius
        state = storage.state
        parityStatus = storage.parityCheckStatus.status
        parityErrors = storage.parityCheckStatus.errors
        let sizes = storage.capacity.kilobytes
        capacity = try sizes.total.fromKiB()
        used = try sizes.used.fromKiB()
        free = try sizes.free.fromKiB()
        guard used <= capacity, free <= capacity - used, (parityErrors ?? 0) >= 0,
              state != "STARTED" || capacity > 0 else { throw ReadFailure.invalid }
        func map(_ drives: [ArrayReply.Storage.Drive]) throws -> [Disk] {
            guard drives.count <= 256 else { throw ReadFailure.invalid }
            return try drives.filter { $0.status != "DISK_NP" }.map(Disk.init)
        }
        disks = try map(storage.disks)
        pools = try map(storage.caches)
        parities = try map(storage.parities)
        self.serviceFailure = serviceFailure
        canReadContainers = account.canRead("DOCKER")
        canReadLogs = canReadContainers && account.canRead("LOGS")
        canReadVMs = account.canRead("VMS")
        let docker = canReadContainers ? extras?.docker?.containers : nil
        let domains = canReadVMs ? extras?.vms?.domains : nil
        dockerAvailable = docker.map { Self.validIDs($0.map(\.id)) } ?? false
        vmsAvailable = domains.map { Self.validIDs($0.map(\.id)) } ?? false
        canReadNetwork = account.canRead("NETWORK")
        linkMbps = canReadNetwork ? extras?.info.networkInterfaces.first { $0.name == "eth0" }?.speed.flatMap { $0 > 0 ? $0 : nil } : nil
        power = account.canRead("UPS") ? extras?.upsDevices.first : nil
        func serviceName(_ name: String?, fallback: String) -> String {
            let text = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? fallback : text
        }
        containers = (dockerAvailable ? docker ?? [] : []).map {
            let state: Service.State = switch $0.state {
            case "RUNNING": .running
            case "PAUSED": .paused
            case "EXITED": .stopped
            default: .unknown
            }
            return Service(id: $0.id, name: serviceName($0.names.first?.trimmingCharacters(in: CharacterSet(charactersIn: "/")), fallback: $0.id),
                           state: state, update: $0.isUpdateAvailable == true, image: $0.image,
                           ports: Set($0.ports?.compactMap(\.display) ?? []).sorted())
        }
        machines = (vmsAvailable ? domains ?? [] : []).map {
            let state: Service.State = switch $0.state {
            case "RUNNING", "IDLE", "SHUTDOWN": .running
            case "PMSUSPENDED", "PAUSED": .paused
            case "SHUTOFF": .stopped
            case "CRASHED": .crashed
            default: .unknown
            }
            return Service(id: $0.id, name: serviceName($0.name, fallback: $0.id), state: state, update: false)
        }
        guard Self.validIDs((disks + pools + parities).map(\.id)) else { throw ReadFailure.invalid }
    }
}

protocol OverviewReading: Sendable {
    func read() async throws -> Overview
}

enum ReadFailure: Error {
    case unavailable, invalid, partial, denied, identity, unsupported
}
@Observable @MainActor
final class OverviewStore {
    enum Phase: Equatable {
        case loading, ready(Overview), failed(ReadFailure)
    }

    private(set) var phase: Phase = .loading
    private var reader: any OverviewReading
    private var request = UUID()
    private var displayedRequest = UUID()
    private(set) var storageRevision = UUID()
    private(set) var containerRevision = UUID()
    private(set) var updates = ContainerUpdates()

    var containerScope: ContainerUpdates.Scope? {
        guard canAccess, let demo = reader as? DemoReader, demo.profile == .tower,
              case .ready(let value) = phase, value.name == demo.profile.name,
              value.dockerAvailable, value.serviceFailure == nil else { return nil }
        return .init(session: sessionID, revision: containerRevision, services: value.containers)
    }

    func beginUpdate(_ action: ContainerUpdates.Action, from scope: ContainerUpdates.Scope) {
        let current = containerScope
        updates.begin(action, from: scope, current: current)
    }

    func resetUpdates(from scope: ContainerUpdates.Scope) {
        guard updates.job == nil, scope == containerScope else { return }
        updates = ContainerUpdates()
    }

    func cancelUpdate(_ job: ContainerUpdates.Job) { updates.cancel(job) }

    func confirmUpdate(_ job: ContainerUpdates.Job) {
        let current = containerScope
        updates.confirm(job, current: current)
    }

    func finishUpdate(_ job: ContainerUpdates.Job) async {
        guard job == updates.job, updates.running, job.scope == containerScope, !Task.isCancelled else { return }
        if job.action == .check {
            let before = displayedRequest
            await reload(for: job.scope.session)
            guard before != displayedRequest else { cancelUpdate(job); return }
        }
        let current = containerScope
        updates.finish(job, current: current)
    }
    @ObservationIgnored private var activeRead: Task<Overview, Error>?

    private func invalidateRead() {
        request = UUID()
        activeRead?.cancel()
        activeRead = nil
    }
    private var cursor = AlertCursor()
    private var unopened = Set<String>()
    private(set) var suspended = false
    private(set) var demoLock = DemoLock()
    var canAccess: Bool { !closed && !suspended && !demoLock.locked }

    var newAlertIDs: Set<String> {
        guard canAccess, case .ready(let value) = phase, value.unread.items != nil else { return [] }
        return unopened
    }

    init(reader: any OverviewReading = DemoReader()) { self.reader = reader }

    @ObservationIgnored private var closed = false

    private func discardReadings() {
        updates = ContainerUpdates()
        invalidateRead()
        phase = .loading
        lastConfirmed = nil
        sessionID = UUID()
    }

    func close() {
        closed = true
        demoLock = DemoLock()
        discardReadings()
        unopened.removeAll()
        cursor = AlertCursor()
    }

    @discardableResult
    func switchTo(_ reader: any OverviewReading) -> Bool {
        guard canAccess else { return false }
        if demoLock.enabled { demoLock.lock() }
        discardReadings()
        cursor = AlertCursor()
        unopened.removeAll()
        self.reader = reader
        return true
    }

    func lockDemo(for session: UUID) {
        guard canAccess, session == sessionID else { return }
        demoLock.lock()
        discardReadings()
    }

    func requestUnlock(for session: UUID, at now: ContinuousClock.Instant = .now) -> UUID? {
        guard !closed, !suspended, session == sessionID else { return nil }
        return demoLock.begin(session: session, at: now)
    }

    func finishUnlock(_ token: UUID, result: DemoLock.Result, at now: ContinuousClock.Instant = .now) {
        guard !closed, !suspended, demoLock.finish(token, session: sessionID, result: result, at: now) else { return }
        sessionID = UUID()
    }

    private(set) var sessionID = UUID()
    private(set) var lastConfirmed: Date?

    func suspend() {
        guard !closed, !suspended else { return }
        suspended = true
        updates = ContainerUpdates()
        demoLock.interrupt()
        invalidateRead()
    }

    func enterBackground(at now: ContinuousClock.Instant = .now, reason: DemoLock.Break = .ordinary) {
        guard !closed else { return }
        suspend()
        demoLock.leave(at: now, reason: reason)
    }

    func resume(at now: Date, instant: ContinuousClock.Instant = .now) {
        guard !closed, suspended else { return }
        demoLock.resume(at: instant)
        if demoLock.locked {
            discardReadings()
            suspended = false
            return
        }
        if case .ready = phase, let lastConfirmed {
            // The combined dashboard uses the shortest Android wake interval (60 s + 5 s).
            let age = now.timeIntervalSince(lastConfirmed)
            if !(0..<65).contains(age) { phase = .loading }
        }
        sessionID = UUID()
        suspended = false
    }

    func reload(for session: UUID) async {
        guard canAccess, session == sessionID, !Task.isCancelled else { return }
        invalidateRead()
        let current = request
        let read = Task { [reader] in
            try Task.checkCancellation()
            return try await reader.read()
        }
        activeRead = read
        defer { if current == request { activeRead = nil } }
        do {
            let overview = try await withTaskCancellationHandler {
                try await read.value
            } onCancel: {
                read.cancel()
            }
            guard current == request, !Task.isCancelled else { return }
            if let unread = overview.unread.items {
                unopened.formIntersection(unread.filter(\.isWarning).map(\.id))
                unopened.formUnion(cursor.accept(unread, now: Date()))
            } else if overview.unread == .unavailable(.denied) {
                unopened.removeAll()
                cursor = AlertCursor()
            }
            // Links to disk and share details capture values from a single response.
            let unchanged = if case .ready(let previous) = phase {
                previous.sameStorage(as: overview)
            } else { false }
            if !unchanged { storageRevision = current }
            let sameContainers = if case .ready(let previous) = phase {
                previous.name == overview.name && previous.containers == overview.containers &&
                previous.canReadContainers == overview.canReadContainers &&
                previous.canReadLogs == overview.canReadLogs && previous.dockerAvailable == overview.dockerAvailable
            } else { false }
            if !sameContainers {
                containerRevision = current
                updates = ContainerUpdates()
            }
            displayedRequest = current
            lastConfirmed = Date()
            phase = .ready(overview)
        } catch {
            guard current == request, !Task.isCancelled else { return }
            updates = ContainerUpdates()
            phase = .failed(error as? ReadFailure ?? .unavailable)
        }
    }

    struct SettingsRequest: Identifiable {
        let id = UUID()
        let profile: DemoProfile
        let session: UUID
        fileprivate let revision: UUID
    }

    func settingsRequest(for profile: DemoProfile) -> SettingsRequest? {
        guard canAccess, case .ready(let value) = phase, value.name == profile.name else { return nil }
        return SettingsRequest(profile: profile, session: sessionID, revision: displayedRequest)
    }

    func accepts(_ settings: SettingsRequest) -> Bool {
        guard canAccess, case .ready(let value) = phase else { return false }
        return settings.session == sessionID && settings.revision == displayedRequest &&
            settings.profile.name == value.name
    }

    struct InboxPresentation: Identifiable {
        let id = UUID()
        let session: UUID
        fileprivate let revision: UUID
        fileprivate let warnings: Set<String>
    }

    var canPresentInbox: Bool {
        guard canAccess, case .ready = phase else { return false }
        return true
    }

    var inboxPresentation: InboxPresentation? {
        guard canPresentInbox else { return nil }
        return InboxPresentation(session: sessionID, revision: displayedRequest, warnings: newAlertIDs)
    }

    func openedAlerts(_ inbox: InboxPresentation?) {
        guard let inbox, canAccess, inbox.session == sessionID,
              inbox.revision == displayedRequest, case .ready(let value) = phase,
              value.unread.items != nil else { return }
        unopened.subtract(inbox.warnings)
    }

    var canPractice: Bool {
        guard canAccess, case .ready(let value) = phase,
              value.name == DemoProfile.tower.name else { return false }
        return value.dockerAvailable && value.vmsAvailable
    }

    var canSimulateWarning: Bool {
        guard canAccess, let demo = reader as? DemoReader, demo.profile == .tower, !demo.includeSampleWarning,
              case .ready(let value) = phase else { return false }
        return value.unread.items != nil
    }

    func simulateWarning(for session: UUID) async {
        guard canAccess, session == sessionID, !Task.isCancelled else { return }
        guard canSimulateWarning, var demo = reader as? DemoReader else { return }
        demo.includeSampleWarning = true
        reader = demo
        await reload(for: session)
    }

    func simulateFailure() {
        guard canAccess else { return }
        invalidateRead()
        updates = ContainerUpdates()
        phase = .failed(.unavailable)
    }
}
