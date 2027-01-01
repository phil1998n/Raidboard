// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

// Closed set of local responses. No URL, mutation, token or user-supplied query.
enum ReadOperation: String, Sendable {
    case identity = "Identity", me = "Me", system = "System", array = "Array"
    case network = "Network", networkPrevious = "NetworkPrevious"
    case routeSamples = "RouteSamples"
    case parityHistory = "ParityHistory"
    case shares = "Shares", unread = "Unread", archive = "Archive"
    case plugins = "Plugins", pluginStatus = "PluginStatus", history = "History"
    case historyDay = "HistoryDay", historyWeek = "HistoryWeek"
    case sizes = "Sizes", logs = "Logs"
    case temperatures = "Temperatures", services = "Services"
}

struct ByteCount: Decodable, Sendable {
    let value: Int64

    init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer()
        if let integer = try? field.decode(Int64.self), integer >= 0 {
            value = integer
        } else if let digits = try? field.decode(String.self), digits.utf8.count <= 19,
                  digits.utf8.allSatisfy({ (48...57).contains($0) }), let integer = Int64(digits) {
            value = integer
        } else { throw ReadFailure.invalid }
    }

    func fromKiB() throws -> Int64 {
        let (bytes, overflow) = value.multipliedReportingOverflow(by: 1024)
        guard !overflow else { throw ReadFailure.invalid }
        return bytes
    }
}

/// Capacity in the GraphQL schema is decimal text in KiB. Disk sizes and
/// counters are BigInt and keep their stricter decoder. One byte is exactly
/// 0.0009765625 KiB, so digits past the tenth cannot change the whole bytes.
struct CapacityKiB: Decodable, Sendable {
    let bytes: Int64

    init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer()
        if let integer = try? field.decode(Int64.self), integer >= 0, integer <= Int64.max / 1024 {
            bytes = integer * 1024
            return
        }
        let raw = try field.decode(String.self)
        guard raw.utf8.count <= 40 else { throw ReadFailure.invalid }
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let whole = Int64(parts[0]), whole <= Int64.max / 1024 else { throw ReadFailure.invalid }
        let digits = parts.count == 2 ? String(parts[1].prefix(10)) : ""
        let fraction = Int64(digits + String(repeating: "0", count: 10 - digits.count)) ?? 0
        bytes = whole * 1024 + fraction * 1024 / 10_000_000_000
    }
}

enum ServerVersion {
    static func parse(_ raw: String?) -> (Int, Int, Int)? {
        guard var raw else { return nil }
        if raw.first == "v" { raw.removeFirst() }
        let segments = raw.split(separator: "+", omittingEmptySubsequences: false)
        guard segments.count == 1 || (segments.count == 2 && !segments[1].isEmpty &&
            segments[1].split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty }) &&
            segments[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-".contains($0)) })) else { return nil }
        let parts = segments[0].split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]),
              a >= 0, b >= 0, c >= 0, "\(a).\(b).\(c)" == segments[0] else { return nil }
        return (a, b, c)
    }

    static func allowsTemperatures(_ api: String?) -> Bool {
        guard let version = parse(api) else { return false }
        return version >= (4, 37, 6)
    }
}

struct Errors: Decodable {
    let errors: [Issue]?
    struct Issue: Decodable {
        let extensions: Details?
        struct Details: Decodable { let code: String? }
    }
}

private struct Envelope<Payload: Decodable>: Decodable {
    let data: Payload
    let extensions: Origin
    struct Origin: Decodable { let fixtureProfile: String }
}

enum DemoProfile: String, CaseIterable, Sendable {
    case tower, studio

    var name: String { self == .tower ? "Demo-Tower" : "Demo-Studio" }
    var prefix: String { self == .tower ? "RB" : "RBStudio" }
}

struct SampleRequest: Sendable {
    let profile: DemoProfile
    let operation: ReadOperation

    func bundled() throws -> Data {
        guard let url = Bundle.main.url(forResource: profile.prefix + operation.rawValue, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { throw ReadFailure.unavailable }
        return data
    }
}

struct DemoReader: OverviewReading {
    var profile: DemoProfile = .tower
    var includeSampleWarning = false
    var overrides: [ReadOperation: Data] = [:]
    var timeout: Duration = .seconds(5)
    var send: @Sendable (SampleRequest) async throws -> Data = { try $0.bundled() }

    func bytes(_ operation: ReadOperation) throws -> Data {
        if let data = overrides[operation] { return data }
        return try SampleRequest(profile: profile, operation: operation).bundled()
    }

    func response<T: Decodable>(_ operation: ReadOperation) throws -> T {
        try Task.checkCancellation()
        return try decode(bytes(operation))
    }

    private func decode<T: Decodable>(_ raw: Data) throws -> T {
        guard raw.count <= 1_048_576 else { throw ReadFailure.invalid }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Errors.self, from: raw) else { throw ReadFailure.invalid }
        if let issues = header.errors, !issues.isEmpty {
            let denied = issues.contains { ["FORBIDDEN", "UNAUTHENTICATED"].contains($0.extensions?.code) }
            throw denied ? ReadFailure.denied : .partial
        }
        guard let reply = try? decoder.decode(Envelope<T>.self, from: raw) else { throw ReadFailure.invalid }
        // This is a label on our synthetic files, never a proof of server identity.
        guard reply.extensions.fixtureProfile == profile.rawValue else { throw ReadFailure.identity }
        return reply.data
    }

    // Only the overview uses the async transport. On-demand local details use response(_:).
    func fetch<T: Decodable>(_ operation: ReadOperation) async throws -> T {
        try Task.checkCancellation()
        if let raw = overrides[operation] { return try decode(raw) }
        let request = SampleRequest(profile: profile, operation: operation)
        let raw = try await withReadDeadline(timeout) {
            do { return try await send(request) }
            catch is CancellationError { throw CancellationError() }
            catch { throw ReadFailure.unavailable }
        }
        return try decode(raw)
    }

    func verifiedIdentity() throws -> Identity {
        try validate(response(.identity))
    }

    private func validate(_ identity: Identity) throws -> Identity {
        guard identity.info.os.hostname == profile.name else { throw ReadFailure.identity }
        let versions = identity.info.versions.core
        guard let server = ServerVersion.parse(versions.unraid), server >= (7, 2, 0) else {
            throw ReadFailure.unsupported
        }
        return identity
    }

    func read() async throws -> Overview {
        let identity = try await validate(fetch(.identity))
        let versions = identity.info.versions.core
        let permissions: Account = try await fetch(.me)
        try permissions.requireViewer()
        let system: SystemReply = try await fetch(.system)
        guard system.info == identity.info else { throw ReadFailure.identity }
        let storage: ArrayReply = try await fetch(.array)
        let temperature: Double?
        if ServerVersion.allowsTemperatures(versions.api) {
            do {
                let sensors: Sensors = try await fetch(.temperatures)
                temperature = sensors.cpuCelsius
            } catch is ReadFailure { temperature = nil }
        } else { temperature = nil }
        let extras: ServicesReply?
        let serviceFailure: ReadFailure?
        do {
            guard permissions.canReadAnyService else { throw ReadFailure.denied }
            extras = try await fetch(.services)
            serviceFailure = nil
        } catch let failure as ReadFailure {
            extras = nil
            serviceFailure = failure
        }
        let supplement = try await supplement(for: permissions)
        let forecasts: [StorageForecast]
        do {
            forecasts = try await storageForecasts(account: permissions, storage: storage.array)
        } catch is ReadFailure { forecasts = [] }
        try Task.checkCancellation()
        return try Overview(account: permissions, info: identity.info, system: system.metrics, storage: storage.array,
                            cpuCelsius: temperature, extras: extras, serviceFailure: serviceFailure,
                            supplement: supplement, forecasts: forecasts,
                            now: Date(timeIntervalSince1970: Double(Self.referenceTime)))
    }
}

struct Identity: Decodable {
    let info: Info
    struct Info: Decodable, Equatable {
        let id: String?
        let os: OS
        let versions: Versions
        struct OS: Decodable, Equatable { let hostname: String; var uptime: String? = nil }
        struct Versions: Decodable, Equatable {
            let core: Core
            struct Core: Decodable, Equatable { let unraid: String; let api: String? }
        }
    }
}

struct Account: Decodable {
    let me: User
    struct User: Decodable {
        let roles: [String]
        let permissions: [Rule]?
        struct Rule: Decodable { let resource: String; let actions: [String] }
    }

    // Explicit, conservative contract for synthetic profiles, not an IAM inference.
    func canRead(_ resource: String) -> Bool {
        me.permissions?.contains { $0.resource == resource && $0.actions.contains("READ_ANY") } == true
    }

    var canReadAnyService: Bool {
        ["DOCKER", "VMS", "NETWORK", "UPS"].contains(where: canRead)
    }

    func requireViewer() throws {
        let grants = me.permissions ?? []
        let readable = Set(grants.filter { $0.actions.contains("READ_ANY") }.map(\.resource))
        guard me.roles == ["VIEWER"], grants.allSatisfy({ $0.actions.allSatisfy { $0 == "READ_ANY" } }),
              readable.isSuperset(of: ["INFO", "ARRAY"])
        else { throw ReadFailure.denied }
    }
}

struct SystemReply: Decodable {
    let info: Identity.Info
    let metrics: Metrics
    struct Metrics: Decodable {
        let cpu: CPU?
        let memory: Memory?
        let sampleUptimeDays: Int?
        struct CPU: Decodable { let percentTotal: Double }
        struct Memory: Decodable {
            let total, available: ByteCount
            let percentTotal: Double
        }
    }
}

struct Sensors: Decodable {
    let metrics: Metrics
    struct Metrics: Decodable {
        let temperature: Temperature?
        struct Temperature: Decodable {
            let sensors: [Sensor]
            struct Sensor: Decodable {
                let id, name: String?
                let type: String
                let current: Reading
                struct Reading: Decodable { let value: Double; let unit: String; let status: String? }
            }
        }
    }

    var cpuCelsius: Double? { summary.first(where: { $0.kind == .cpu })?.celsius }
}

/// Used only for display measurements. A corrupt scalar is unavailable,
/// while identity, grants, device identifiers and state remain mandatory.
@propertyWrapper
struct DisplayReading<Value: Decodable>: Decodable {
    let wrappedValue: Value?
    init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) { wrappedValue = try? Value(from: decoder) }
}

extension DisplayReading: Sendable where Value: Sendable {}

extension KeyedDecodingContainer {
    func decode<T>(_ type: DisplayReading<T>.Type, forKey key: Key) throws -> DisplayReading<T> {
        try decodeIfPresent(type, forKey: key) ?? DisplayReading(wrappedValue: nil)
    }
}

struct ArrayReply: Decodable {
    let array: Storage
    struct Storage: Decodable {
        var id: String? = nil
        let state: String
        @DisplayReading var capacity: Capacity?
        let disks, caches, parities: [Drive]
        let parityCheckStatus: Parity
        struct Capacity: Decodable {
            @DisplayReading var kilobytes: Sizes?
            struct Sizes: Decodable {
                @DisplayReading var total: CapacityKiB?
                @DisplayReading var used: CapacityKiB?
                @DisplayReading var free: CapacityKiB?
            }
        }
        struct Drive: Decodable {
            let id: String
            let name, status, color, device, fsType: String?
            @DisplayReading var size: ByteCount?
            @DisplayReading var fsSize: ByteCount?
            @DisplayReading var fsUsed: ByteCount?
            @DisplayReading var fsFree: ByteCount?
            let numErrors: ByteCount?
            let temp: Int?
            let isSpinning: Bool?
            let warnTemperatureCelsius, criticalTemperatureCelsius: Int?
        }
    }
}

struct ServicesReply: Decodable {
    let docker: Docker?
    let vms: VMs?
    let info: Info
    let upsDevices: [PowerReport]
    init(docker: Docker?, vms: VMs?, info: Info?, upsDevices: [PowerReport]?) {
        self.docker = docker
        self.vms = vms
        self.info = info ?? Info(networkInterfaces: [])
        self.upsDevices = upsDevices ?? []
    }

    private enum Keys: CodingKey { case docker, vms, info, upsDevices }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        docker = try? box.decode(Docker.self, forKey: .docker)
        vms = try? box.decode(VMs.self, forKey: .vms)
        info = (try? box.decode(Info.self, forKey: .info)) ?? Info(networkInterfaces: [])
        upsDevices = (try? box.decode([PluginElement<PowerReport>].self, forKey: .upsDevices).compactMap(\.value)) ?? []
    }
    struct Docker: Decodable {
        let containers: [Container]
        struct Container: Decodable {
            let id, state: String
            let names: [String]
            var displayName: String {
                let text = names.first?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return text.isEmpty ? id : text
            }
            let status, iconUrl, webUiUrl: String?
            let autoStart: Bool?
            let isUpdateAvailable: Bool?
            let image: String?
            let ports: [Port]?
            struct Port: Decodable {
                let privatePort, publicPort: Int?
                let type: String?
                var display: String? {
                    guard let port = publicPort, (1...65535).contains(port) else { return nil }
                    let target = privatePort.flatMap { (1...65535).contains($0) ? String($0) : nil }
                    return "\(port) → \(target ?? "?")/" + (type ?? "?").lowercased()
                }
            }
        }
    }
    struct VMs: Decodable {
        let domains: [VM]?
        struct VM: Decodable { let id, state: String; let name: String? }
    }
    struct Info: Decodable {
        let networkInterfaces: [Interface]
        struct Interface: Decodable { let name: String; let speed: Int? }
    }
}

func withReadDeadline<Output: Sendable>(
    _ timeout: Duration, operation: @escaping @Sendable () async throws -> Output
) async throws -> Output {
    try Task.checkCancellation()
    let deadline = ContinuousClock.now.advanced(by: timeout)
    // One reply wins. A late producer can finish its current fixture but cannot publish
    // or trigger another operation. Do not join an uncooperative producer on timeout.
    let (stream, replies) = AsyncThrowingStream<Output, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let transfer = Task {
        do {
            try Task.checkCancellation()
            let data = try await operation()
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw ReadFailure.unavailable }
            replies.yield(data)
            replies.finish()
        } catch is CancellationError {
            replies.finish(throwing: CancellationError())
        } catch let reason as ReadFailure {
            replies.finish(throwing: reason)
        } catch {
            replies.finish(throwing: ReadFailure.unavailable)
        }
    }
    let timer = Task {
        try await Task.sleep(until: deadline, clock: .continuous)
        replies.finish(throwing: ReadFailure.unavailable)
    }
    defer {
        transfer.cancel()
        timer.cancel()
        replies.finish()
    }
    var result = stream.makeAsyncIterator()
    guard let raw = try await result.next() else { throw CancellationError() }
    try Task.checkCancellation()
    return raw
}
