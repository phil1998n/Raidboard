// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation

/// A one-operation read, never a reusable credential or a callback that
/// accepts caller-defined GraphQL. Every query uses the same pinned target.
struct ServerExtras: Sendable {
    let target: ReadingTarget
    let watch: ServerPathWatch
    let store: any ProfileStorage
    let probe: ServerAccess.Probe
    var requiresWarningConsent = false

    private struct Envelope<T: Decodable>: Decodable { let data: T }
    private struct Installed: Decodable { let installedUnraidPlugins: [String] }
    private struct Interfaces: Decodable {
        let info: Details
        struct Details: Decodable { let id: String; let networkInterfaces: [WakePlan.Adapter] }
    }
    private struct Log: Decodable {
        let logFile: Row
        struct Row: Decodable { let content: String }
    }

    private func check() async throws {
        try Task.checkCancellation()
        try watch.requireCurrent()
        if requiresWarningConsent {
            guard let vault = store as? DeviceKeychain, try await vault.warningProfiles().contains(target.server)
            else { throw ProfileIssue.changed }
        } else {
            guard try await store.profiles().contains(target.server) else { throw ProfileIssue.changed }
        }
        try watch.requireCurrent()
        try Task.checkCancellation()
    }

    private struct Client: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        let owner: ServerExtras
        let server: VerifiedServer
        let secret: String
        var description: String { "ServerExtras" }
        var debugDescription: String { description }

        func fetch<T: Decodable>(_ request: URLRequest) async throws -> T {
            try await owner.check()
            let endpoint = owner.target.endpoint
            guard server.certificate.expiry > Date(), request.url == endpoint.url else { throw ReadFailure.tlsDate }
            let reply = try await withReadDeadline(.seconds(12)) { try await server.transfer(request) }
            try await owner.check()
            guard reply.url == endpoint.url, !(300..<400).contains(reply.status) else { throw ReadFailure.identity }
            if [401,403].contains(reply.status) { throw ReadFailure.denied }
            guard reply.status == 200 else { throw ReadFailure.unavailable }
            let decoder = JSONDecoder()
            guard reply.data.count <= 1_048_576,
                  ["application/json","application/graphql-response+json"].contains(reply.mime?.lowercased()),
                  let errors = try? decoder.decode(Errors.self, from: reply.data),
                  let meta = try? decoder.decode(ServerMetadata.self, from: reply.data) else { throw ReadFailure.invalid }
            guard meta.extensions?.fixtureProfile == nil else { throw ReadFailure.identity }
            if let issues = errors.errors, !issues.isEmpty {
                if issues.contains(where: { ["UNAUTHENTICATED","UNAUTHORIZED","FORBIDDEN"].contains($0.extensions?.code) }) {
                    throw ReadFailure.denied
                }
                throw ReadFailure.partial
            }
            guard let box = try? decoder.decode(Envelope<T>.self, from: reply.data) else { throw ReadFailure.invalid }
            return box.data
        }

        func read<T: Decodable>(_ query: ServerQuery) async throws -> T {
            try await fetch(query.request(for: owner.target.endpoint, key: secret))
        }

        func query<T: Decodable>(_ name: String, _ body: String, _ variables: [String: String] = [:]) async throws -> T {
            try await fetch(owner.target.endpoint.graphQL(name, document: "query \(name) \(body)",
                                                         variables: variables, key: secret))
        }

        func line(_ file: String) async throws -> Data {
            let log: Log = try await query("LastLogLine", "($file: String!) { logFile(path: $file, lines: 1) { content } }",
                                           ["file": file])
            return Data(log.logFile.content.utf8)
        }
    }

    private func client(requiring resource: String) async throws -> Client {
        try await check()
        let saved = target.server
        let server = try await saved.verifiedChannel(for: target.endpoint, alternate: target.alternate,
                                                    watch: watch, probe: probe)
        try await check()
        let key = target.alternate ? try await store.alternateSecret(for: saved) : try await store.secret(for: saved)
        guard (1...8192).contains(key.count), key.allSatisfy({ (33...126).contains($0) }) else { throw ReadFailure.denied }
        let client = Client(owner: self, server: server, secret: String(decoding: key, as: UTF8.self))
        let identity: Identity = try await client.read(.identity)
        guard identity.info.id == saved.serverID, identity.info.os.hostname == saved.hostname else { throw ReadFailure.identity }
        guard let version = ServerVersion.parse(identity.info.versions.core.unraid), version >= (7,2,0) else {
            throw ReadFailure.unsupported
        }
        let account: Account = try await client.read(.me)
        guard try account.serverReadAccess().canRead(resource) else { throw ReadFailure.denied }
        return client
    }

    private func powerCheck(_ client: Client) async throws -> ContinuousClock.Instant {
        let start = ContinuousClock.now
        let live: PowerSnapshot = try await client.query("PowerCheck", PowerSnapshot.query)
        try await check()
        return try live.validate(target.server, started: start)
    }

    func checkPower() async throws {
        guard !ToolEnvironment.viewOnly else { throw ReadFailure.denied }
        _ = try await powerCheck(client(requiring: "ARRAY"))
    }

    func power(_ action: ServerPower, password: Data, transfer: PluginWeb.Transfer? = nil) async throws {
        guard !ToolEnvironment.viewOnly else { throw ReadFailure.denied }
        let client = try await client(requiring: "ARRAY")
        _ = try await powerCheck(client)
        let web = PluginWeb(certificate: client.server.certificate, check: {
            try await check()
            guard !ToolEnvironment.viewOnly else { throw ReadFailure.denied }
        })
        let command = PluginWeb.Command.power(action, verify: { try await powerCheck(client) })
        if let transfer { try await web.perform(command, password: password, transfer: transfer) }
        else { try await web.perform(command, password: password) }
    }

    func unreadWarnings() async throws -> [Notice] {
        let client = try await client(requiring: "NOTIFICATIONS")
        let page: NoticesReply = try await client.read(.notifications(archived: false))
        try await check()
        let rows = page.notifications.list
        guard rows.count <= 50, Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ $0.type == "UNREAD" && (1...512).contains($0.id.utf8.count)
                  && !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  && ($0.timestamp == nil || $0.date != nil) }) else { throw ReadFailure.invalid }
        return rows.filter(\.isWarning)
    }

    func wakeAddresses() async throws -> WakePlan {
        let client = try await client(requiring: "NETWORK")
        let rows: Interfaces = try await client.query("WakeInterfaces", "{ info { id networkInterfaces { name ipAddress macAddress } } }")
        guard rows.info.id == target.server.serverID else { throw ReadFailure.identity }
        return WakePlan(discovered: rows.info.networkInterfaces)
    }

    func changePlugin(_ change: PluginChange, password: Data) async throws {
        let client = try await client(requiring: "LOGS")
        try await check()
        let web = PluginWeb(certificate: client.server.certificate, check: {
            try await check()
            guard !ToolEnvironment.viewOnly else { throw ReadFailure.denied }
        })
        try await web.submit(change, password: password)
    }

    func plugin(now: Int64 = Int64(Date().timeIntervalSince1970), includeExpired: Bool = false) async throws -> PluginReading {
        let client = try await client(requiring: "LOGS")
        let installed: Installed = try await client.query("Plugins", "{ installedUnraidPlugins }")
        guard installed.installedUnraidPlugins.contains("raidboard.plg") else { return .state(.absent) }
        let status = try await client.line("raidboard.json")
        let state = PluginSnapshot.parse(line: status, now: now)
        if includeExpired, state == .stale {
            return .active(try PluginValues(status: status, features: [], now: now, histories: [:], array: nil))
        }
        guard case .current(let features) = state else { return .state(state) }
        var histories = [HistoryPeriod: PluginHistory]()
        var array: ArrayReply?
        if features.contains(.history) {
            for (period, file) in [(HistoryPeriod.day,"raidboard-day.json"),(.week,"raidboard-week.json"),
                                    (.weeks,"raidboard-weeks.json")] {
                do {
                    let bytes = try await client.line(file)
                    if let data = try? JSONDecoder().decode(PluginHistory.self, from: bytes), period.accepts(data, at: now) {
                        histories[period] = data
                    }
                } catch ReadFailure.partial, ReadFailure.invalid, ReadFailure.unavailable { continue }
            }
            if histories[.weeks] != nil {
                do { array = try await client.read(.array) }
                catch ReadFailure.partial, ReadFailure.invalid, ReadFailure.unavailable { array = nil }
            }
        }
        try await check()
        return .active(try PluginValues(status: status, features: features, now: now, histories: histories, array: array))
    }
}
