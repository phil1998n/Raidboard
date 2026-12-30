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

private struct Errors: Decodable {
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
        let deadline = ContinuousClock.now.advanced(by: timeout)
        // One reply wins. A late producer can finish its current fixture but cannot publish
        // or trigger another operation. Do not join an uncooperative producer on timeout.
        let (stream, replies) = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let transfer = Task {
            do {
                try Task.checkCancellation()
                let data = try await send(request)
                try Task.checkCancellation()
                guard ContinuousClock.now < deadline else { throw ReadFailure.unavailable }
                replies.yield(data)
                replies.finish()
            } catch is CancellationError {
                replies.finish(throwing: CancellationError())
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
        try Task.checkCancellation()
        return try Overview(account: permissions, info: identity.info, system: system.metrics, storage: storage.array,
                            cpuCelsius: temperature, extras: extras, serviceFailure: serviceFailure,
                            supplement: supplement)
    }
}

struct Identity: Decodable {
    let info: Info
    struct Info: Decodable, Equatable {
        let os: OS
        let versions: Versions
        struct OS: Decodable, Equatable { let hostname: String }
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
                let type: String
                let current: Reading
                struct Reading: Decodable { let value: Double; let unit: String }
            }
        }
    }

    var cpuCelsius: Double? {
        metrics.temperature?.sensors.compactMap { sensor -> Double? in
            guard ["CPU_PACKAGE", "CPU_CORE"].contains(sensor.type) else { return nil }
            let t = sensor.current.value
            let c: Double
            switch sensor.current.unit {
            case "CELSIUS": c = t
            case "FAHRENHEIT": c = (t - 32) / 1.8
            case "KELVIN": c = t - 273.15
            case "RANKINE": c = t / 1.8 - 273.15
            default: return nil
            }
            return c > 0 && c < 120 ? c : nil
        }.max()
    }
}

struct ArrayReply: Decodable {
    let array: Storage
    struct Storage: Decodable {
        let state: String
        let capacity: Capacity
        let disks, caches, parities: [Drive]
        let parityCheckStatus: Parity
        struct Parity: Decodable { let status: String; let errors: Int? }
        struct Capacity: Decodable {
            let kilobytes: Sizes
            struct Sizes: Decodable { let total, used, free: ByteCount }
        }
        struct Drive: Decodable {
            let id: String
            let name, status, color: String?
            let size, fsSize, fsUsed, fsFree, numErrors: ByteCount?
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
            let isUpdateAvailable: Bool?
            let image: String?
            let ports: [Port]?
            struct Port: Decodable {
                let privatePort, publicPort: Int?
                let type: String?
                var display: String? {
                    guard let port = publicPort, (1...65535).contains(port) else { return nil }
                    return "\(port) → \(privatePort ?? port)/" + (type ?? "?").lowercased()
                }
            }
        }
    }
    struct VMs: Decodable {
        let domains: [VM]?
        struct VM: Decodable { let id, name, state: String }
    }
    struct Info: Decodable {
        let networkInterfaces: [Interface]
        struct Interface: Decodable { let name: String; let speed: Int? }
    }
}
