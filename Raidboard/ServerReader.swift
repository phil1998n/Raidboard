// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

private struct ServerEnvelope<T: Decodable>: Decodable {
    let data: T
}

struct ServerMetadata: Decodable {
    let extensions: Extensions?
    struct Extensions: Decodable { let fixtureProfile: String? }
}

/// An optional section may fail independently. Endpoint drift, expired
/// credentials and unexpected demo data always invalidate the entire read.
private enum SessionFailure: Error {
    case lost(ReadFailure)
    case missingParityFile
}

struct ServerReader: OverviewReading, CustomStringConvertible, CustomDebugStringConvertible {
    typealias Transfer = @Sendable (URLRequest) async throws -> ServerReply

    private let endpoint: ServerEndpoint
    private let key: String
    private let send: Transfer
    private let timeout: Duration
    private let expected: ServerIdentity?
    private let batch: ServerBatch?
    private let trace: ReadingTrace?
    var description: String { "ServerReader" }
    var debugDescription: String { description }

    struct ServerIdentity: Equatable, Sendable {
        let id, hostname: String
    }

    init(endpoint: ServerEndpoint, key: Data, expected: ServerIdentity? = nil,
         timeout: Duration = .seconds(12), batch: ServerBatch? = nil, trace: ReadingTrace? = nil,
         send: @escaping Transfer) throws {
        guard (1...8192).contains(key.count), key.allSatisfy({ (33...126).contains($0) }) else {
            throw ReadFailure.denied
        }
        self.endpoint = endpoint
        self.key = String(decoding: key, as: UTF8.self)
        self.expected = expected
        self.batch = batch
        self.trace = trace
        self.send = send
        self.timeout = timeout
    }

    private func fetch<T: Decodable & Sendable>(_ query: ServerQuery, absent: T? = nil) async throws -> T {
        let display = query.interval != nil
        @Sendable func load() async throws -> T {
            do { return try await request(query, allowPartial: display) }
            // A GraphQL error without usable data: the service is not running.
            catch ReadFailure.partial where absent != nil { return absent! }
        }
        guard let batch else { return try await load() }
        return try await batch.load(query) { try await load() }
    }

    private func request<T: Decodable & Sendable>(_ query: ServerQuery, allowPartial: Bool = false) async throws -> T {
        try Task.checkCancellation()
        let request = try query.request(for: endpoint, key: key)
        let reply: ServerReply
        do {
            reply = try await withReadDeadline(timeout) { try await send(request) }
        } catch let reason as ReadFailure {
            switch reason {
            case .identity, .denied, .tls, .resolution, .tlsName, .tlsDate, .tlsPeriod, .tlsUsage, .tlsIssuer,
                        .connectionLost, .certificateChanged: throw SessionFailure.lost(reason)
            default: throw reason
            }
        }
        guard reply.url.absoluteString == endpoint.url.absoluteString, !(300..<400).contains(reply.status) else {
            throw SessionFailure.lost(.identity)
        }
        guard reply.status != 401 && reply.status != 403 else { throw SessionFailure.lost(.denied) }
        guard reply.status == 200 || reply.status == 400 else { throw ReadFailure.unavailable }
        let raw = reply.data
        let decoder = JSONDecoder()
        guard ["application/json", "application/graphql-response+json"].contains(reply.mime?.lowercased()),
              raw.count <= 1_048_576 else {
            trace?.format(query)
            throw ReadFailure.invalid
        }
        guard let header = try? decoder.decode(Errors.self, from: raw),
              let metadata = try? decoder.decode(ServerMetadata.self, from: raw) else {
            trace?.format(query, json: true)
            throw ReadFailure.invalid
        }
        guard metadata.extensions?.fixtureProfile == nil else { throw SessionFailure.lost(.identity) }
        if let issues = header.errors, !issues.isEmpty {
            let codes = issues.map { $0.extensions?.code }
            if codes.contains("UNAUTHENTICATED") || codes.contains("UNAUTHORIZED") {
                throw SessionFailure.lost(.denied)
            }
            if codes.contains("FORBIDDEN") { throw ReadFailure.denied }
            if query == .parityHistory, reply.status == 200, ParityReply.isMissingFile(raw) {
                throw SessionFailure.missingParityFile
            }
            if codes.allSatisfy({ $0 == "GRAPHQL_VALIDATION_FAILED" }) { throw ReadFailure.unsupported }
            // Never take a partial identity, grant, inventory check or detail.
            // A read-only dashboard query can return usable data and errors.
            guard allowPartial, reply.status == 200,
                  let response = try? decoder.decode(ServerEnvelope<T>.self, from: raw) else { throw ReadFailure.partial }
            batch?.markPartial(query)
            try Task.checkCancellation()
            return response.data
        }
        let payload: ServerEnvelope<T>
        guard reply.status == 200 else {
            trace?.format(query)
            throw ReadFailure.invalid
        }
        do { payload = try decoder.decode(ServerEnvelope<T>.self, from: raw) }
        catch {
            trace?.decoding(error, query: query)
            throw ReadFailure.invalid
        }
        try Task.checkCancellation()
        return payload.data
    }

    private func verified() async throws -> (ServerIdentity, Identity.Info) {
        let value: Identity = try await fetch(.identity)
        let info = value.info
        guard let id = info.id,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !info.os.hostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReadFailure.identity
        }
        let server = ServerIdentity(id: id, hostname: info.os.hostname)
        if let expected, server != expected { throw ReadFailure.identity }
        guard let version = ServerVersion.parse(info.versions.core.unraid), version >= (7, 2, 0) else {
            throw ReadFailure.unsupported
        }
        return (server, info)
    }

    /// Fetch identity and grants outside the poll cache for each explicit detail.
    private func verifyDetail(_ previous: Overview) async throws -> Account {
        guard expected != nil, batch == nil else { throw ReadFailure.identity }
        _ = try await verified()
        let raw: Account = try await request(.me)
        let current = try raw.serverReadAccess()
        guard previous.visibleResources.allSatisfy(current.canRead) else { throw ReadFailure.denied }
        return current
    }

    func verifyAdmin(_ page: AdminPage, previous: Overview) async throws {
        switch page.target {
        case .server: _ = try await verifyDetail(previous)
        case .template(let row): try await verifyContainer(row, in: previous, logs: false, template: true)
        case .share(let row):
            let account = try await verifyDetail(previous)
            guard account.canRead("SHARE"), let name = row.rawName else { throw ReadFailure.denied }
            let reply: SharesReply = try await request(.shares)
            guard Overview.validIDs(reply.shares.map(\.id)),
                  reply.shares.filter({ $0.name == name }).count == 1,
                  reply.shares.contains(where: { $0.id.utf8.elementsEqual(row.id.utf8) && $0.name == name })
            else { throw ReadFailure.identity }
        }
    }

    private func verifyContainer(_ item: Overview.Service, in previous: Overview, logs: Bool, template: Bool = false) async throws {
        guard previous.canReadContainers, previous.dockerAvailable,
              previous.containers.contains(where: item.sameDetail) else { throw ReadFailure.identity }
        guard !logs || previous.canReadLogs else { throw ReadFailure.denied }
        let current = try await verifyDetail(previous)
        guard current.canRead("DOCKER"), !logs || current.canRead("LOGS") else { throw ReadFailure.denied }
        let inventory: Docker = try await request(.containersBasic)
        guard let rows = inventory.docker?.containers, Overview.validIDs(rows.map(\.id)),
              let row = rows.first(where: { $0.id.utf8.elementsEqual(item.id.utf8) }),
              row.displayName == item.name, row.image == item.image else { throw ReadFailure.identity }
        if template {
            // The template path is keyed by the raw Docker name. A fallback
            // ID or display-only whitespace trimming cannot identify a file.
            guard let name = row.names.first,
                  name.utf8.elementsEqual(item.name.utf8) || name.utf8.elementsEqual(("/" + item.name).utf8),
                  rows.filter({ $0.displayName == item.name }).count == 1 else { throw ReadFailure.identity }
        }
    }


    /// A mutation never goes through the query cache, schema fallback for writes,
    /// or the automatic poll schedule. One preflight and one POST per target.
    func execute(_ action: ServerAction, previous: Overview, password: String = "",
                 dispatch: @escaping Transfer) async throws {
        guard endpoint.url.scheme == "https", action.allowed(in: previous) else { throw ReadFailure.denied }
        do {
            let grants = try await verifyDetail(previous)
            guard grants.canRead(action.area.rawValue), grants.controlAreas.contains(action.area) else {
                throw ReadFailure.denied
            }
            switch action {
            case .archive, .archiveAll:
                let page: NoticesReply = try await request(.notifications(archived: false))
                guard action.matchesUnread(page.notifications.list) else { throw ReadFailure.identity }
            case .array(let command, let target):
                if command == .stop {
                    let containers: [Overview.Service]?
                    let machines: [Overview.Service]?
                    if grants.canRead("DOCKER") {
                        let inventory: Docker = try await request(.containersBasic)
                        containers = inventory.docker?.containers.map(\.service)
                    } else { containers = nil }
                    if grants.canRead("VMS") {
                        do {
                            let inventory: Machines = try await request(.vms)
                            machines = inventory.vms?.domains?.map(\.service)
                        } catch ReadFailure.partial where !previous.vmsAvailable {
                            // The VM service is off or unreadable. The sheet already
                            // showed the VM count as unknown before this approval.
                            machines = nil
                        }
                    } else { machines = nil }
                    guard Overview.validIDs(containers?.map(\.id) ?? []), Overview.validIDs(machines?.map(\.id) ?? []),
                          StopImpact(containers: containers, machines: machines) == StopImpact(previous)
                    else { throw ReadFailure.identity }
                }
                let storage: ArrayReply = try await request(.array)
                guard target == ArrayTarget(storage.array) else { throw ReadFailure.identity }
            case .vm:
                let inventory: Machines = try await request(.vms)
                guard let items = inventory.vms?.domains?.map(\.service), action.matches(items) else {
                    throw ReadFailure.identity
                }
            case .containers, .updateAll, .checkForUpdates:
                let inventory: Docker
                do { inventory = try await request(.containers) }
                catch ReadFailure.unsupported { inventory = try await request(.containersBasic) }
                guard let items = inventory.docker?.containers.map(\.service), action.matches(items) else {
                    throw ReadFailure.identity
                }
            }
            try Task.checkCancellation()
            let mutation = try action.request(for: endpoint, key: key, password: password)
            let result = try await withReadDeadline(.seconds(90)) { try await dispatch(mutation) }
            try action.validate(result, endpoint: endpoint)
        } catch SessionFailure.lost(let reason) { throw reason }
    }

    func logs(of item: Overview.Service, in previous: Overview) async throws -> Result<[LogLine], ReadFailure> {
        do {
            try await verifyContainer(item, in: previous, logs: true)
            do {
                let page: ContainerLogReply = try await request(.containerLogs(item.id))
                guard !page.docker.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ReadFailure.invalid
                }
                return .success(try page.docker.logs.checked(for: item.id).reversed())
            } catch let reason as ReadFailure {
                switch reason {
                case .partial, .invalid, .unsupported, .unavailable: return .failure(reason)
                default: throw reason
                }
            }
        } catch SessionFailure.lost(let reason) { throw reason }
    }

    func usage(of item: Overview.Service, in previous: Overview) async throws -> Result<ContainerUsage, ReadFailure> {
        do {
            try await verifyContainer(item, in: previous, logs: false)
            do {
                let sizes: ContainerSizes = try await request(.containerSizes)
                guard let id = sizes.docker.id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { throw ReadFailure.invalid }
                return .success(try sizes.selected(item.id))
            } catch let reason as ReadFailure {
                switch reason {
                case .partial, .invalid, .unsupported, .unavailable: return .failure(reason)
                default: throw reason
                }
            }
        } catch SessionFailure.lost(let reason) { throw reason }
    }

    /// On-demand only. A detail is not an update and must never reuse the polling cache.
    func parityRuns(for previous: Overview) async throws -> ReadSection<ParityRun> {
        guard !previous.parities.isEmpty else { throw ReadFailure.identity }
        do {
            _ = try await verifyDetail(previous)
            do {
                let reply: ParityReply = try await request(.parityHistory)
                return .loaded(try reply.runs(at: Date()))
            } catch SessionFailure.missingParityFile {
                return .loaded([])
            } catch let reason as ReadFailure {
                switch reason {
                case .partial, .invalid, .unsupported, .unavailable: return .unavailable(reason)
                default: throw reason
                }
            }
        } catch SessionFailure.lost(let reason) { throw reason }
    }

    func read() async throws -> Overview {
        try await snapshot().value
    }

    struct Snapshot: Sendable {
        let identity: ServerIdentity
        let endpoint: ServerEndpoint
        let value: Overview
        let captured: Date

        fileprivate init(identity: ServerIdentity, endpoint: ServerEndpoint, value: Overview) {
            self.identity = identity
            self.endpoint = endpoint
            self.value = value
            captured = Date()
        }
    }

    func snapshot() async throws -> Snapshot {
        do {
            let (identity, info) = try await verified()
            let raw: Account = try await fetch(.me)
            let account = try raw.serverReadAccess()
            let system: SystemReply? = try await section(.system)
            if let system, system.info.id != info.id || system.info.os.hostname != info.os.hostname ||
                system.info.versions != info.versions { throw ReadFailure.identity }
            let storage: ArrayReply? = try await section(.array)
            let array = storage?.array ?? ArrayReply.Storage(state: "UNKNOWN", capacity: nil, disks: [], caches: [],
                                                             parities: [], parityCheckStatus: .unavailable)
            let metrics = SystemReply.Metrics(cpu: system?.metrics.cpu, memory: system?.metrics.memory, sampleUptimeDays: nil)
            let sensors: Sensors? = try await optional(.temperatures, allowed: ServerVersion.allowsTemperatures(info.versions.core.api))
            let services = try await services(for: account, identity: identity)
            let supplement = try await Supplement.load(
                for: account, fetchShares: { try await fetch(.shares) },
                fetchNotices: { try await fetch(.notifications(archived: $0)) }
            )
            try Task.checkCancellation()
            let value = try Overview(account: services.account, info: info, system: metrics, storage: array,
                                     cpuCelsius: sensors?.cpuCelsius, extras: services.values, serviceFailure: nil,
                                     supplement: supplement, interfaces: services.interfaces,
                                     arrayFresh: batch?.plan.arrayFresh ?? true, trace: trace,
                                     bootedAt: ReadingTimestamp(system?.info.os.uptime)?.date,
                                     thermals: sensors?.summary ?? [])
            return Snapshot(identity: identity, endpoint: endpoint, value: value)
        } catch SessionFailure.lost(let reason) { throw reason }
    }

    private func section<T: Decodable & Sendable>(_ query: ServerQuery) async throws -> T? {
        do { return try await fetch(query) }
        catch ReadFailure.unavailable, ReadFailure.partial { return nil }
        // Keep malformed standalone responses diagnosable. A dashboard
        // tracks this failure and can retry just the affected section.
        catch ReadFailure.invalid where batch != nil { return nil }
    }

    private func optional<T: Decodable & Sendable>(_ query: ServerQuery, allowed: Bool) async throws -> T? {
        guard allowed else { return nil }
        do { return try await fetch(query) }
        catch is ReadFailure { return nil }
    }

    private struct Docker: Decodable { let docker: ServicesReply.Docker? }
    private struct Machines: Decodable { let vms: ServicesReply.VMs? }
    private struct Power: Decodable { let upsDevices: [PowerReport] }

    private struct Services {
        let values: ServicesReply
        let account: Account
        let interfaces: ReadSection<InterfaceReading>
    }

    private func services(for account: Account, identity: ServerIdentity) async throws -> Services {
        var denied = Set<String>()
        func service<T: Decodable & Sendable>(_ resource: String, _ query: ServerQuery, fallback: ServerQuery? = nil,
                                              absent: T? = nil) async throws -> T? {
            guard account.canRead(resource) else { return nil }
            do {
                do { return try await fetch(query, absent: absent) }
                catch ReadFailure.unsupported {
                    guard let fallback else { return nil }
                    return try await fetch(fallback)
                }
            } catch ReadFailure.denied {
                // A section can lose permission after Me. Never retry a denial
                // using a different query, or preserve the earlier grant.
                denied.insert(resource)
                return nil
            } catch is ReadFailure { return nil }
        }

        let docker: Docker? = try await service("DOCKER", .containers, fallback: .containersBasic)
        let machines: Machines? = try await service("VMS", .vms)
        let network: NetworkReply? = try await service("NETWORK", .network)
        let interfaces: ReadSection<InterfaceReading>
        if let network {
            guard network.info.id == identity.id else { throw SessionFailure.lost(.identity) }
            do {
                let rows = try batch?.readings(network, endpoint: endpoint, identity: identity) ?? network.sample().rows
                interfaces = .loaded(rows)
            } catch { interfaces = .unavailable(.invalid) }
        } else if denied.contains("NETWORK") || !account.canRead("NETWORK") {
            interfaces = .unavailable(.denied)
        } else {
            interfaces = .unavailable(.unavailable)
        }
        // Unraid answers with an error when no UPS daemon runs. As on Android,
        // that means there is no UPS, not that a reading went missing.
        let power: Power? = try await service("UPS", .ups, absent: Power(upsDevices: []))
        let permissions = account.me.permissions?.filter { !denied.contains($0.resource) }
        let effective = Account(me: Account.User(roles: account.me.roles, permissions: permissions))
        let values = ServicesReply(docker: docker?.docker, vms: machines?.vms, info: nil, upsDevices: power?.upsDevices)
        return Services(values: values, account: effective, interfaces: interfaces)
    }
}

/// The four areas authorized via API key in Android 1.3. Root operations
/// never follow from these grants. Order also defines the Unraid scope list.
enum ServerArea: String, CaseIterable, Sendable {
    case array = "ARRAY", docker = "DOCKER", vms = "VMS", notifications = "NOTIFICATIONS"
}

extension Account {
    var controlAreas: Set<ServerArea> {
        Set((me.permissions ?? []).compactMap {
            $0.actions.contains("UPDATE_ANY") ? ServerArea(rawValue: $0.resource) : nil
        })
    }

    /// Keep each grant separate. UPDATE_ANY never implies READ_ANY.
    /// Normalize ADMIN once so later section denials override its grants.
    func serverReadAccess() throws -> Account {
        let administrator = me.roles.contains("ADMIN")
        let resources = ["INFO", "ARRAY", "DOCKER", "VMS", "NETWORK", "SHARE", "NOTIFICATIONS", "LOGS", "UPS"]
        let updates = administrator ? Set(ServerArea.allCases) : controlAreas
        let rules = resources.compactMap { resource -> User.Rule? in
            var actions = [String]()
            if administrator || canRead(resource) { actions.append("READ_ANY") }
            if let area = ServerArea(rawValue: resource), updates.contains(area) { actions.append("UPDATE_ANY") }
            return actions.isEmpty ? nil : User.Rule(resource: resource, actions: actions)
        }
        let account = Account(me: User(roles: me.roles, permissions: rules))
        guard account.canRead("INFO"), account.canRead("ARRAY") else { throw ReadFailure.denied }
        return account
    }
}
