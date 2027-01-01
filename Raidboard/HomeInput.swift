// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

struct HomeInput: Sendable {
    enum Choice: Equatable { case standard(ServerEndpoint), local(LANAddress) }
    private let endpoint: ServerEndpoint
    private let plain: Bool
    private let automatic: Bool
    private let hostname: String?

    init(_ raw: String) throws {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        plain = input.lowercased().hasPrefix("http://")
        automatic = !plain && !input.lowercased().hasPrefix("https://")
        let authority = plain ? String(input.dropFirst(7)) : automatic ? input : String(input.dropFirst(8))
        endpoint = try ServerEndpoint("https://" + authority)
        guard let host = endpoint.url.host else { throw ReadFailure.invalid }
        let local = host.hasSuffix(".local") || (!host.contains(".") && !host.contains(":"))
        hostname = local ? (host.hasSuffix(".local") ? host : host + ".local") : nil
        guard !plain || local || endpoint.home != nil else { throw ReadFailure.invalid }
    }

    var direct: Choice? {
        guard hostname == nil else { return nil }
        guard let ip = endpoint.home else { return .standard(endpoint) }
        if plain { return (try? LANAddress("http://" + ip.authority)).map(Choice.local) }
        return automatic ? nil : .local(ip)
    }

    @MainActor private func addresses() async throws -> [String] {
        guard let hostname else { return endpoint.home.map { [$0.ip] } ?? [] }
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { return hostname == "tower.local" ? ["192.168.10.240", "192.168.10.12"] : [] }
        #endif
        var results = Set<String>()
        let request = BonjourRequest { event in
            if case let .address(ip, add) = event {
                if add && results.count < 24 { results.insert(ip) }
                if !add { results.remove(ip) }
            }
        }
        defer { request.close() }
        request.addresses(hostname + ".", on: 0)
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(100))
            if !results.isEmpty { try await Task.sleep(for: .milliseconds(400)); break }
        }
        return results.sorted()
    }

    func resolve() async throws -> Choice {
        if let direct { return direct }
        let ips = try await addresses()
        let suffix = endpoint.url.port.map { ":\($0)" } ?? ""
        let origins = ips.map { ($0.contains(":") ? "[" + $0 + "]" : $0) + suffix }
        let tls = origins.compactMap { try? LANAddress(pinned: "https://" + $0) }
        guard !tls.isEmpty else { throw ReadFailure.resolution }
        if !plain {
            do { return .local(try await Self.pick(tls)) }
            catch let reason as ReadFailure {
                guard automatic, [.connectionLost, .unavailable].contains(reason) else { throw reason }
            }
        }
        try Task.checkCancellation()
        // Only a bare address can suggest HTTP. The warning and explicit
        // confirmation still precede sending a key to the displayed literal.
        return .local(try await Self.pick(origins.compactMap { try? LANAddress("http://" + $0) }))
    }

    static func reachable(_ target: LANAddress) async throws {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled {
            switch target.origin {
            case "https://192.168.10.12:5443", "https://[fd00::7]:5443", "http://192.168.10.17:8080": return
            case "https://192.168.10.240:5443": throw ReadFailure.invalid
            default: throw ReadFailure.connectionLost
            }
        }
        #endif
        do {
            try await withReadDeadline(.seconds(4)) {
                _ = try await HomeTransport.anonymous(target, discovery: true)
            }
        } catch let issue as ConnectionDiagnostic { throw issue.reason }
    }

    static func pick(_ choices: [LANAddress],
                     probe: @escaping @Sendable (LANAddress) async throws -> Void = reachable) async throws -> LANAddress {
        var error: ReadFailure = .connectionLost
        for offset in stride(from: 0, to: choices.count, by: 4) {
            try Task.checkCancellation()
            let group = choices[offset..<min(offset + 4, choices.count)]
            let replies = await withTaskGroup(of: (Int, ReadFailure?).self) { tasks in
                for index in group.indices {
                    let item = group[index]
                    tasks.addTask {
                        do { try await probe(item); return (index, nil) }
                        catch { return (index, error as? ReadFailure ?? .connectionLost) }
                    }
                }
                var answer = [(Int, ReadFailure?)]()
                for await reply in tasks { answer.append(reply) }
                return answer.sorted { $0.0 < $1.0 }
            }
            try Task.checkCancellation()
            for (index, failure) in replies {
                guard let failure else { return choices[index] }
                if ![.connectionLost, .unavailable].contains(failure) { error = failure }
            }
        }
        throw error
    }
}
