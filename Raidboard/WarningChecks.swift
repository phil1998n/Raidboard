// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import CryptoKit
import Foundation

/// A device-local cursor. Never persist addresses, API keys, names or notice text.
struct WarningRecord: Codable, Equatable, Sendable {
    enum Failure: String, Codable { case offline, access }
    let revision: UUID
    private(set) var lastSuccess: Date?
    var attempted: Date?
    var failure: Failure?
    private var since: Date?
    private var remembered = [Data]()

    init(_ server: SavedServer) { revision = server.revision }

    mutating func accept(_ notices: [Notice], now: Date) -> Bool {
        let cutoff = since.map { min($0, now) }
        var high = cutoff ?? .distantPast
        var recent = [Data]()
        var fresh = false
        let previous = Set(remembered)
        for notice in notices.prefix(50) where notice.isWarning {
            let hash = Data(SHA256.hash(data: Data((revision.uuidString + notice.id).utf8)))
            guard !recent.contains(hash) else { continue }
            recent.append(hash)
            if let date = notice.date { high = max(high, date) }
            if let cutoff, !previous.contains(hash), notice.date.map({ $0 >= cutoff }) ?? true {
                fresh = true
            }
        }
        let current = Set(recent)
        remembered = Array((recent + remembered.filter { !current.contains($0) }).prefix(300))
        since = min(high, now)
        attempted = now
        lastSuccess = now
        failure = nil
        return fresh
    }
}

/// A single read against the saved primary HTTPS address. Do not select another
/// address after a path change or attempt to repair certificates in the background.
struct WarningReader: Sendable {
    let store: any ProfileStorage
    var requiresConsent = false
    var source: @Sendable (ServerEndpoint) -> ServerPathWatch.Source = ServerPathWatch.device
    var probe: ServerAccess.Probe = ServerAccessScreen.probe

    func read(_ server: SavedServer) async throws -> [Notice] {
        let target = try ReadingTarget(server)
        guard target.endpoint.url.scheme == "https" else { throw ReadFailure.denied }
        let path = ServerPathWatch(source: source(target.endpoint), onLoss: {})
        defer { path.stop() }
        try await path.wait(for: .seconds(3))
        let session = ServerExtras(target: target, watch: path, store: store, probe: probe,
                                   requiresWarningConsent: requiresConsent)
        return try await session.unreadWarnings()
    }
}
