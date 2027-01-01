// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

/// Unraid rounds the two counters independently, including per-drive
/// rounding. Neither their sum nor their difference is a measured value.
enum StorageReading {
    static func positive(_ value: Int64?) -> Int64? {
        guard let value, value > 0 else { return nil }
        return value
    }

    static func valid(_ value: Int64?, for capacity: Int64?) -> Int64? {
        guard let capacity = positive(capacity), let value, (0...capacity).contains(value) else { return nil }
        return value
    }
}

struct Overview: Equatable, Sendable {
    let name, unraid: String
    let api: String?
    let sampleUptimeDays: Int?
    let bootedAt: Date?
    let thermals: [ThermalReading]
    let cpu: Double?
    let memoryTotal, memoryAvailable: Int64?
    let cpuCelsius: Double?
    let canReadNetwork: Bool
    let linkMbps: Int?
    private(set) var interfaces: ReadSection<InterfaceReading>?

    mutating func clearRates() {
        guard case .loaded(var rows) = interfaces, rows.contains(where: { $0.rates != nil }) else { return }
        for index in rows.indices { rows[index].rates = nil }
        interfaces = .loaded(rows)
    }

    let power: PowerReport?
    let hasUniquePowerName: Bool
    var battery: Int? { power?.charge }
    let capacity, used, free: Int64?
    let state: String
    let parity: ParityCheck
    let arrayTarget: ArrayTarget
    var parityStatus: String { parity.status }
    var parityErrors: Int? { parity.errors }
    let disks, pools, parities: [Disk]
    let forecasts: [StorageForecast]
    let shares: ReadSection<Share>
    let unread, archived: ReadSection<Notice>
    let containers, machines: [Service]
    let serviceFailure: ReadFailure?
    let canReadContainers, canReadVMs, canReadLogs: Bool
    let controlAreas: Set<ServerArea>
    let dockerAvailable, vmsAvailable: Bool
    var visibleResources: Set<String> {
        var result: Set<String> = ["INFO", "ARRAY"]
        if canReadContainers { result.insert("DOCKER") }
        if canReadVMs { result.insert("VMS") }
        if canReadNetwork { result.insert("NETWORK") }
        if power != nil { result.insert("UPS") }
        if shares.items != nil { result.insert("SHARE") }
        if unread.items != nil || archived.items != nil { result.insert("NOTIFICATIONS") }
        return result
    }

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
        parities == next.parities && parity == next.parity && shares == next.shares && forecasts == next.forecasts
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
            capacity = StorageReading.positive(try? (mounted ? raw.fsSize : raw.size)?.fromKiB())
            used = mounted ? StorageReading.valid(try? raw.fsUsed?.fromKiB(), for: capacity) : nil
            free = mounted ? StorageReading.valid(try? raw.fsFree?.fromKiB(), for: capacity) : nil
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
        var status: String?
        var autoStart: Bool?
        var webUI: URL?
        var running: Bool { state == .running }
    }

    init(account: Account, info: Identity.Info, system: SystemReply.Metrics, storage: ArrayReply.Storage,
         cpuCelsius: Double?, extras: ServicesReply?, serviceFailure: ReadFailure?,
         supplement: Supplement, interfaces: ReadSection<InterfaceReading>? = nil,
         forecasts: [StorageForecast] = [], now: Date = Date(), arrayFresh: Bool = true, trace: ReadingTrace? = nil,
         bootedAt: Date? = nil, thermals: [ThermalReading] = []) throws {
        var areas = account.controlAreas
        if supplement.unread == .unavailable(.denied) || supplement.archived == .unavailable(.denied) {
            areas.remove(.notifications)
        }
        controlAreas = areas
        self.forecasts = account.canRead("LOGS") ? forecasts : []
        shares = supplement.shares
        unread = supplement.unread
        archived = supplement.archived
        name = info.os.hostname
        unraid = info.versions.core.unraid
        api = info.versions.core.api
        sampleUptimeDays = system.sampleUptimeDays.flatMap { $0 > 0 ? $0 : nil }
        cpu = system.cpu?.percentTotal
        if let cpu, !(0...100).contains(cpu) { trace?.mark(.cpu); throw ReadFailure.invalid }
        if let memory = system.memory {
            guard memory.total.value > 0, memory.available.value <= memory.total.value,
                  (0...100).contains(memory.percentTotal) else { trace?.mark(.memory); throw ReadFailure.invalid }
        }
        memoryTotal = system.memory?.total.value
        memoryAvailable = system.memory?.available.value
        self.cpuCelsius = cpuCelsius
        self.bootedAt = bootedAt.flatMap { $0 <= now ? $0 : nil }
        self.thermals = thermals
        state = storage.state
        arrayTarget = ArrayTarget(storage)
        parity = ParityCheck(storage.parityCheckStatus, state: state, fresh: arrayFresh, now: now)
        let sizes = storage.capacity?.kilobytes
        capacity = StorageReading.positive(sizes?.total?.bytes)
        used = StorageReading.valid(sizes?.used?.bytes, for: capacity)
        free = StorageReading.valid(sizes?.free?.bytes, for: capacity)
        guard (parity.errors ?? 0) >= 0 else { trace?.mark(.parity); throw ReadFailure.invalid }
        func map(_ drives: [ArrayReply.Storage.Drive]) throws -> [Disk] {
            guard drives.count <= 256 else { trace?.mark(.devices); throw ReadFailure.invalid }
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
        self.interfaces = canReadNetwork ? interfaces : .unavailable(.denied)
        if let interfaces = self.interfaces {
            linkMbps = interfaces.items?.first { $0.up == true && $0.speed != nil }?.speed
        } else {
            linkMbps = extras?.info.networkInterfaces.first { $0.name == "eth0" }?.speed.flatMap { $0 > 0 ? $0 : nil }
        }
        let devices = account.canRead("UPS") ? extras?.upsDevices ?? [] : []
        power = devices.first
        if let name = devices.first?.name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hasUniquePowerName = devices.filter { $0.name == name }.count == 1
        } else { hasUniquePowerName = false }
        containers = (dockerAvailable ? docker ?? [] : []).map(\.service)
        machines = (vmsAvailable ? domains ?? [] : []).map(\.service)
        guard Self.validIDs((disks + pools + parities).map(\.id)) else { trace?.mark(.ids); throw ReadFailure.invalid }
    }
}

protocol OverviewReading: Sendable {
    func read() async throws -> Overview
}

enum ReadFailure: Error {
    case resolution, tlsName, tlsDate, tlsPeriod, tlsUsage, tlsIssuer
    case unavailable, invalid, partial, denied, identity, unsupported, tls, connectionLost, certificateChanged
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

    private(set) var machineRevision = UUID()
    private(set) var machineDemo = MachineDemo()

    var machineScope: MachineDemo.Scope? {
        guard canAccess, let demo = reader as? DemoReader, demo.profile == .tower,
              case .ready(let value) = phase, value.name == demo.profile.name,
              value.canReadVMs, value.vmsAvailable, value.serviceFailure == nil else { return nil }
        return .init(session: sessionID, revision: machineRevision, generation: machineDemo.generation,
                     machines: value.machines.map(machineDemo.display))
    }

    func beginMachine(_ command: MachineDemo.Command, on target: Overview.Service, from scope: MachineDemo.Scope) {
        guard scope == machineScope else { return }
        machineDemo.begin(command, on: target, from: scope)
    }

    func cancelMachine(_ request: MachineDemo.Request) { machineDemo.cancel(request) }

    func confirmMachine(_ request: MachineDemo.Request) {
        guard request.scope == machineScope else { return }
        machineDemo.confirm(request)
    }

    func resetMachines(from scope: MachineDemo.Scope) {
        guard scope == machineScope, machineDemo.pending == nil else { return }
        machineDemo = MachineDemo()
    }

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
        machineDemo = MachineDemo()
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
        machineDemo = MachineDemo()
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
            let sameMachines = if case .ready(let previous) = phase {
                previous.name == overview.name && previous.machines == overview.machines &&
                previous.canReadVMs == overview.canReadVMs && previous.vmsAvailable == overview.vmsAvailable &&
                previous.serviceFailure == overview.serviceFailure
            } else { false }
            if !sameMachines {
                machineRevision = current
                machineDemo = MachineDemo()
            }
            displayedRequest = current
            lastConfirmed = Date()
            phase = .ready(overview)
        } catch {
            guard current == request, !Task.isCancelled else { return }
            updates = ContainerUpdates()
            machineDemo = MachineDemo()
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
        guard machineScope != nil, containerScope != nil, case .ready(let value) = phase else { return false }
        // Practice starts from fixed samples, independent of both local simulations.
        return value.containers.contains { $0.id == "docker:immich" && $0.name == Practice.Target.container.name && $0.running } &&
            value.machines.contains { $0.id == "vm:1" && $0.name == Practice.Target.vm.name && $0.state == .stopped }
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
        machineDemo = MachineDemo()
        phase = .failed(.unavailable)
    }
}
