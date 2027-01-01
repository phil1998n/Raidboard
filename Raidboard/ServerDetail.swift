// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

@MainActor @Observable
final class ServerDetail: Identifiable {
    enum Request: Sendable { case history, usage(Overview.Service), logs(Overview.Service) }
    enum Output: Sendable {
        case history(ReadSection<ParityRun>)
        case usage(Result<ContainerUsage, ReadFailure>)
        case logs(Result<[LogLine], ReadFailure>)
    }

    let id = UUID()
    let request: Request
    private(set) var logRevision = UUID()
    var output: Output? {
        didSet { if case .logs = output { logRevision = UUID() } }
    }

    init(_ request: Request) { self.request = request }

    var runs: ReadSection<ParityRun>? {
        if case .history(let rows) = output { return rows }
        return nil
    }

    var logs: Result<[LogLine], ReadFailure>? {
        if case .logs(let value) = output { return value }
        return nil
    }

    var usage: Result<ContainerUsage, ReadFailure>? {
        if case .usage(let value) = output { return value }
        return nil
    }

    nonisolated static func read(_ operation: Request, profile: SavedServer, alternate: Bool,
                                 endpoint: ServerEndpoint,
                                 store: any ProfileStorage, watch: ServerPathWatch, previous: Overview,
                                 probe: ServerAccess.Probe) async throws -> Output {
        @Sendable func validateBinding() async throws {
            try Task.checkCancellation()
            try watch.requireCurrent()
            guard try await store.profiles().contains(profile) else { throw ProfileIssue.changed }
            try Task.checkCancellation()
            try watch.requireCurrent()
        }

        try await validateBinding()
        let channel = try await profile.verifiedChannel(for: endpoint, alternate: alternate, watch: watch, probe: probe)
        try await validateBinding()
        guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
        let secret = alternate ? try await store.alternateSecret(for: profile) : try await store.secret(for: profile)
        let reader = try ServerReader(endpoint: endpoint, key: secret, expected: profile.identity) { request in
            try await validateBinding()
            guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
            let reply = try await channel.transfer(request)
            try watch.requireCurrent()
            return reply
        }
        let result: Output = switch operation {
        case .history: .history(try await reader.parityRuns(for: previous))
        case .usage(let item): .usage(try await reader.usage(of: item, in: previous))
        case .logs(let item): .logs(try await reader.logs(of: item, in: previous))
        }
        try await validateBinding()
        guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
        return result
    }
}
